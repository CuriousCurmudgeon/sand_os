defmodule SandOS.Launcher do
  @moduledoc """
  The launcher: the apps, then the watchfaces. Selecting an app opens it;
  selecting a watchface makes it the one shown (and kept across reboots).
  """
  use SandOS.App, name: "Launcher"

  alias SandOS.UI.Menu

  # SandOS.Apps starts the launcher with what to list: it cannot be called
  # back while it does.
  def init(%{apps: apps, watchfaces: faces, watchface: current}) do
    entries =
      for(m <- apps, do: {:app, m}) ++ for(m <- faces, do: {:watchface, m})

    labels =
      for {kind, m} <- entries do
        case kind do
          :app -> SandOS.App.name(m)
          :watchface -> if(m == current, do: "• ", else: "  ") <> SandOS.App.name(m)
        end
      end

    {:ok, %{menu: %{title: "Apps", items: labels, selected: 0}, entries: entries}}
  end

  def handle_input({:button, dir, :pressed}, state) when dir in [:up, :down] do
    {:ok, %{state | menu: Menu.move(state.menu, dir, nil)}}
  end

  def handle_input({:button, :select, :pressed}, state) do
    case Enum.at(state.entries, state.menu.selected) do
      {:app, m} -> SandOS.Apps.open_async(m)
      {:watchface, m} -> SandOS.Apps.set_watchface_async(m)
    end

    {:ok, state}
  end

  def handle_input({:scroll, dir}, state), do: {:ok, %{state | menu: Menu.scroll(state.menu, dir)}}

  def handle_input({:tap, _x, y}, state) do
    case Menu.tap(state.menu, y, SandOS.Display.size()) do
      nil -> {:ok, state}
      menu -> handle_input({:button, :select, :pressed}, %{state | menu: menu})
    end
  end

  def handle_input(_, state), do: {:ok, state}

  def render(state), do: Menu.render(state.menu, SandOS.Display.size())
end
