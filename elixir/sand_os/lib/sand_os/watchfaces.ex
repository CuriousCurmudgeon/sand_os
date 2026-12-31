defmodule SandOS.Watchfaces do
  @moduledoc """
  Chooses the watchface: Up and Down go through them, each shown as it will
  look, ticking. Select keeps the one shown, across reboots too.
  """
  use SandOS.App, name: "Watchfaces", icon: :watch, heap_kib: 96

  alias SandOS.UI.Color

  @strip_h 28

  # SandOS.Apps starts it with what there is: it cannot be called back while
  # it does.
  def init(%{watchfaces: faces, watchface: current}) do
    index = Enum.find_index(faces, &(&1 == current)) || 0
    {:ok, show(%{faces: faces, current: current, index: index, face: nil})}
  end

  def handle_input({:button, dir, :pressed}, s) when dir in [:up, :down] do
    step = if dir == :up, do: -1, else: 1
    n = length(s.faces)
    {:ok, show(%{s | index: rem(s.index + step + n, n)})}
  end

  def handle_input({:button, :select, :pressed}, s) do
    SandOS.Apps.set_watchface_async(Enum.at(s.faces, s.index))
    {:ok, s}
  end

  def handle_input({:tap, _, _}, s), do: handle_input({:button, :select, :pressed}, s)

  def handle_input({:swipe, :left}, s), do: handle_input({:button, :down, :pressed}, s)
  def handle_input(_, s), do: {:ok, s}

  # Ticks and whatever else the watchface asked for.
  def handle_info(message, s) do
    module = Enum.at(s.faces, s.index)

    if function_exported?(module, :handle_info, 2) do
      {:ok, face} = module.handle_info(message, s.face)
      {:ok, %{s | face: face}}
    else
      {:ok, s}
    end
  end

  def render(s) do
    {w, h} = SandOS.Display.size()
    module = Enum.at(s.faces, s.index)
    mark = if module == s.current, do: "• ", else: ""

    module.render(s.face) ++
      [
        {:rect, 0, h - @strip_h, w, @strip_h, Color.vivid_cerulean()},
        {:text, 0, h - @strip_h, w, mark <> SandOS.App.name(module), :gothic_24_bold, Color.white(), :center}
      ]
  end

  # The watchface runs in this process: the one before leaves its ticks.
  defp show(s) do
    for unit <- [:second, :minute], do: SandOS.Time.unsubscribe(unit)
    {:ok, face} = Enum.at(s.faces, s.index).init([])
    %{s | face: face}
  end
end
