defmodule SandOS.Timeline.App do
  @moduledoc """
  The timeline: what is next at the top when it opens, what was above. Up and
  Down move, Select shows one pin.
  """
  use SandOS.App, name: "Timeline"

  alias SandOS.Timeline
  alias SandOS.Timeline.View
  alias SandOS.UI.Color

  def init(_) do
    {pins, now, offset} = Timeline.pins()
    {:ok, %{pins: pins, now: now, offset: offset, selected: next(pins, now, offset), scroll: nil}}
  end

  @doc "The first pin that is not over, or the last one."
  def next(pins, now, offset) do
    Enum.find_index(pins, &(Timeline.local_end(&1, offset) >= now)) || max(0, length(pins) - 1)
  end

  # scroll: nil in the list, the lines scrolled in a pin.
  def handle_input({:button, :up, :pressed}, %{scroll: nil} = s), do: {:ok, %{s | selected: max(0, s.selected - 1)}}

  def handle_input({:button, :down, :pressed}, %{scroll: nil} = s),
    do: {:ok, %{s | selected: max(0, min(length(s.pins) - 1, s.selected + 1))}}

  def handle_input({:button, :select, :pressed}, %{scroll: nil, pins: [_ | _]} = s), do: {:ok, %{s | scroll: 0}}
  def handle_input({:button, :up, :pressed}, %{scroll: n} = s) when n != nil, do: {:ok, %{s | scroll: max(0, n - 1)}}

  def handle_input({:button, :down, :pressed}, %{scroll: n} = s) when n != nil,
    do: {:ok, %{s | scroll: min(n + 1, View.last_scroll(Enum.at(s.pins, s.selected), SandOS.Display.size()))}}

  # Up and Down stop at the ends already, as a finger should.
  def handle_input({:scroll, dir}, s), do: handle_input({:button, dir, :pressed}, s)

  # Where the pins are is the view's matter: a tap opens the selected one.
  def handle_input({:tap, _, _}, %{scroll: nil} = s), do: handle_input({:button, :select, :pressed}, s)
  def handle_input(_, s), do: {:ok, s}

  def handle_back(%{scroll: nil}), do: :close
  def handle_back(s), do: {:ok, %{s | scroll: nil}}

  def render(%{pins: []}) do
    {w, _} = SandOS.Display.size()
    [{:fill, Color.white()}, {:text, 0, 90, w, "Nothing planned", :gothic_24_bold, Color.dark_gray(), :center}]
  end

  def render(%{scroll: nil} = s), do: View.list(s.pins, s.selected, s.now, s.offset, SandOS.Display.size())

  def render(s) do
    pin = Enum.at(s.pins, s.selected)
    View.detail(pin, s.scroll, s.now, s.offset, Color.vivid_cerulean(), SandOS.Display.size())
  end
end
