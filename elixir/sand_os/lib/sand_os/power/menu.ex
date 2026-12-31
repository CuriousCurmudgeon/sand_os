defmodule SandOS.Power.Menu do
  @moduledoc """
  Restart, shut down, or erase all data. Each asks first: Up does it, any other
  button does not.

  Erasing takes what the user put on the watch: settings, installed apps and
  the paired phone. Unlike stock's factory reset it leaves the firmware, which
  stock erases to have the phone install it again.
  """
  use SandOS.App, name: "Power", icon: :power

  @compile {:no_warn_undefined, [:sandos_storage, :sandos_sys]}

  # What services keep besides `SandOS.Storage`: SandOS.Notify, its Prefs, SandOS.Timeline.
  @files ["sandos-notify", "sandos-app-prefs", "sandos-timeline"]

  alias SandOS.UI
  alias SandOS.UI.{Color, Menu}

  @items [
    restart: {"Restart", "Restart the watch?", "Restarting"},
    shut_down: {"Shut down", "Shut down? The Back button turns the watch on again.", "Shutting down"},
    erase: {"Erase all data", "Erase settings, alarms, notifications, installed apps and the paired phone?", "Erasing"}
  ]

  # For the screen to show what happens, and for a phone to be forgotten.
  @after_ms 700

  # ask: the action asked about; doing: the one that goes on.
  def init(_), do: {:ok, %{selected: 0, ask: nil, doing: nil}}

  def handle_input(_, %{doing: doing} = s) when doing != nil, do: {:ok, s}
  def handle_input({:button, :up, :pressed}, %{ask: action} = s) when action != nil, do: {:ok, start(s, action)}
  def handle_input({:button, _, :pressed}, %{ask: action} = s) when action != nil, do: {:ok, %{s | ask: nil}}

  def handle_input({:button, :select, :pressed}, s) do
    {action, _} = Enum.at(@items, s.selected)
    {:ok, %{s | ask: action}}
  end

  # A question is answered with the buttons.
  def handle_input({:scroll, dir}, %{ask: nil} = s), do: {:ok, %{s | selected: Menu.scroll(menu(s), dir).selected}}

  def handle_input({:tap, _x, y}, %{ask: nil} = s) do
    case Menu.tap(menu(s), y, SandOS.Display.size()) do
      nil -> {:ok, s}
      menu -> handle_input({:button, :select, :pressed}, %{s | selected: menu.selected})
    end
  end

  def handle_input({:button, dir, :pressed}, s) when dir in [:up, :down],
    do: {:ok, %{s | selected: Menu.move(menu(s), dir, nil).selected}}

  def handle_input(_, s), do: {:ok, s}

  def handle_back(%{doing: doing} = s) when doing != nil, do: {:ok, s}
  def handle_back(%{ask: nil}), do: :close
  def handle_back(s), do: {:ok, %{s | ask: nil}}

  defp start(s, action) do
    if action == :erase, do: erase()
    :erlang.send_after(@after_ms, self(), {:go, action})
    %{s | ask: nil, doing: action}
  end

  defp erase do
    SandOS.Bluetooth.forget()
    for name <- SandOS.Installer.installed(), do: SandOS.Installer.uninstall(name)
  end

  def handle_info({:go, :shut_down}, _), do: SandOS.Restart.power_off()

  def handle_info({:go, :restart}, _), do: SandOS.Restart.restart()

  # Last, and then at once, so that nothing that still runs writes to it again.
  def handle_info({:go, :erase}, _) do
    for key <- SandOS.Storage.keys(), do: SandOS.Storage.delete(key)
    for file <- @files, do: :sandos_storage.delete_file(file)
    :sandos_sys.reboot(:normal)
  end

  def handle_info(_, s), do: {:ok, s}

  def render(s), do: draw(s, SandOS.Display.size())

  @doc false
  def draw(%{doing: doing}, {w, h}) when doing != nil do
    {_, {_, _, text}} = List.keyfind(@items, doing, 0)
    [{:fill, Color.black()}, {:text, 0, div(h, 2) - 18, w, text, :gothic_24_bold, Color.white(), :center}]
  end

  def draw(%{ask: nil} = s, size), do: Menu.render(menu(s), size)

  def draw(%{ask: action}, {w, h}) do
    {_, {name, question, _}} = List.keyfind(@items, action, 0)
    lines = SandOS.Notify.View.wrap(question, :gothic_24, w - 12)

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.red()},
      {:text, 0, 2, w, UI.fit(name, :gothic_24_bold, w - 12), :gothic_24_bold, Color.white(), :center}
    ] ++
      for({{line, font}, i} <- Enum.with_index(lines), do: {:text, 6, 42 + i * 26, line, font, Color.black()}) ++
      [{:text, 0, h - 40, w - 8, "Up: yes", :gothic_24_bold, Color.red(), :right}]
  end

  defp menu(s), do: %{title: "Power", items: for({_, {name, _, _}} <- @items, do: name), selected: s.selected}
end
