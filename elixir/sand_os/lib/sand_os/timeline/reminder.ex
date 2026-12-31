defmodule SandOS.Timeline.Reminder do
  @moduledoc "A reminder that is due. Up comes back in ten minutes, Down scrolls, Select or Back closes."
  use SandOS.App, name: "Reminder", popup: 1

  alias SandOS.Timeline
  alias SandOS.Timeline.View
  alias SandOS.UI.Color

  def init(_) do
    {_, now, offset} = Timeline.pins()
    {:ok, %{now: now, offset: offset, item: Timeline.due(), scroll: 0}}
  end

  def handle_back(s), do: closed(s) |> back()
  defp back({:close, _}), do: :close
  defp back(other), do: other

  def handle_input({:button, :up, :pressed}, %{item: item} = s) when item != nil do
    Timeline.snooze(item)
    closed(s)
  end

  def handle_input({:button, :select, :pressed}, s), do: closed(s)

  def handle_input({:button, :down, :pressed}, %{item: item} = s) when item != nil,
    do: {:ok, %{s | scroll: min(s.scroll + 1, View.last_scroll(item, SandOS.Display.size()))}}

  def handle_input({:scroll, dir}, s) when dir == :down, do: handle_input({:button, :down, :pressed}, s)
  def handle_input(_, s), do: {:ok, s}

  # Of several, one after the other.
  defp closed(s) do
    if s.item, do: Timeline.done(s.item)
    s = %{s | item: Timeline.due(), scroll: 0}
    if s.item, do: {:ok, s}, else: {:close, s}
  end

  def render(%{item: nil}), do: [{:fill, Color.white()}]

  def render(s) do
    {w, h} = size = SandOS.Display.size()

    View.detail(s.item, s.scroll, s.now, s.offset, Color.orange(), size) ++
      [{:rect, 0, h - 22, w, 22, Color.white()}, {:text, 0, h - 22, w - 6, "Up: in 10 min", :gothic_18, Color.dark_gray(), :right}]
  end
end
