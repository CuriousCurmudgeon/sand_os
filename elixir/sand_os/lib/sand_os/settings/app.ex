defmodule SandOS.Settings.App do
  @moduledoc "The settings. Select goes to the next choice."
  use SandOS.App, name: "Settings", icon: :settings

  alias SandOS.Settings
  alias SandOS.UI.Menu

  def init(_), do: {:ok, 0}

  def handle_input({:button, dir, :pressed}, selected) when dir in [:up, :down],
    do: {:ok, Menu.move(menu(selected), dir, nil).selected}

  def handle_input({:button, :select, :pressed}, selected) do
    {key, _, _, _} = Enum.at(Settings.all(), selected)
    Settings.put(key, Settings.next(key, Settings.get(key)))
    show(key)
    {:ok, selected}
  end

  def handle_input({:scroll, dir}, selected), do: {:ok, Menu.scroll(menu(selected), dir).selected}

  def handle_input({:tap, _x, y}, selected) do
    case Menu.tap(menu(selected), y, SandOS.Display.size()) do
      nil -> {:ok, selected}
      menu -> handle_input({:button, :select, :pressed}, menu.selected)
    end
  end

  def handle_input(_, selected), do: {:ok, selected}

  # Have the user see or feel what was chosen.
  defp show(key) when key in [:brightness, :light_ms], do: SandOS.Power.light_on()
  defp show(:vibration), do: SandOS.Power.vibrate(:short)
  defp show(_), do: :ok

  def render(selected), do: Menu.render(menu(selected), SandOS.Display.size())

  defp menu(selected) do
    items = for {key, label, _, _} <- Settings.all(), do: {label, Settings.label(key, Settings.get(key))}
    %{title: "Settings", items: items, selected: selected}
  end
end
