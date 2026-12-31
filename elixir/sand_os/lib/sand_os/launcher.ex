defmodule SandOS.Launcher do
  @moduledoc "The launcher: the apps; select opens one."
  use SandOS.App, name: "Launcher"

  alias SandOS.UI.Menu

  # SandOS.Apps starts the launcher with what to list: it cannot be called
  # back while it does.
  def init(%{apps: apps}) do
    labels = for m <- apps, do: {:icon, SandOS.App.icon(m), SandOS.App.name(m)}
    {:ok, %{menu: %{title: "Apps", items: labels, selected: 0}, apps: apps}}
  end

  def handle_input({:button, dir, :pressed}, state) when dir in [:up, :down] do
    {:ok, %{state | menu: Menu.move(state.menu, dir, nil)}}
  end

  def handle_input({:button, :select, :pressed}, state) do
    SandOS.Apps.open_async(Enum.at(state.apps, state.menu.selected))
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
