defmodule SandOS.QuickLaunch.App do
  @moduledoc "Which app each button opens from the watchface: select a button, then its app."
  use SandOS.App, name: "Quick launch", icon: :launch

  alias SandOS.QuickLaunch
  alias SandOS.UI.Menu

  # SandOS.Apps starts it with what there is: it cannot be called back while
  # it does.
  def init(%{apps: apps, quick_launch: chosen}) do
    apps = for m <- apps, m != __MODULE__, do: m
    {:ok, slots(%{apps: apps, chosen: chosen}, 0)}
  end

  # The list of buttons.
  defp slots(s, selected) do
    items =
      for {slot, name} <- QuickLaunch.slots() do
        case Map.get(s.chosen, slot) do
          nil -> name
          module -> name <> ": " <> SandOS.App.name(module)
        end
      end

    Map.merge(s, %{slot: nil, menu: %{title: "Quick launch", items: items, selected: selected}})
  end

  # The apps for one of them, nothing first.
  defp choices(s, index) do
    {slot, name} = Enum.at(QuickLaunch.slots(), index)
    choices = [nil | s.apps]
    current = Enum.find_index(choices, &(&1 == Map.get(s.chosen, slot))) || 0
    names = ["Nothing" | for(m <- s.apps, do: SandOS.App.name(m))]
    %{s | slot: {index, slot}, menu: %{title: name, items: names, selected: current}}
  end

  def handle_input({:button, dir, :pressed}, s) when dir in [:up, :down],
    do: {:ok, %{s | menu: Menu.move(s.menu, dir, nil)}}

  def handle_input({:button, :select, :pressed}, %{slot: nil} = s), do: {:ok, choices(s, s.menu.selected)}

  def handle_input({:button, :select, :pressed}, %{slot: {index, slot}} = s) do
    module = Enum.at([nil | s.apps], s.menu.selected)
    SandOS.Apps.set_quick_launch_async(slot, module)
    {:ok, slots(%{s | chosen: QuickLaunch.choose(s.chosen, slot, module)}, index)}
  end

  def handle_input({:scroll, dir}, s), do: {:ok, %{s | menu: Menu.scroll(s.menu, dir)}}

  def handle_input({:tap, _x, y}, s) do
    case Menu.tap(s.menu, y, SandOS.Display.size()) do
      nil -> {:ok, s}
      menu -> handle_input({:button, :select, :pressed}, %{s | menu: menu})
    end
  end

  def handle_input(_, s), do: {:ok, s}

  def handle_back(%{slot: nil}), do: :close
  def handle_back(%{slot: {index, _}} = s), do: {:ok, slots(s, index)}

  def render(s), do: Menu.render(s.menu, SandOS.Display.size())
end
