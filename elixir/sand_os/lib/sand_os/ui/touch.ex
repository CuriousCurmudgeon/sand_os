defmodule SandOS.UI.Touch do
  @moduledoc """
  What a finger on the screen means. Pure: `event/2` takes the touch events of
  `SandOS.Input` and gives what they add up to:

      {:tap, x, y}
      {:scroll, :up | :down}      every 24 pixels of a drag; :down shows what is below
      {:swipe, :left | :right}

  A touch is one of the three: a drag that began upwards never ends in a tap.
  """

  # A finger that moves less than this only taps.
  @still 12
  @step 24
  @swipe 50

  def new, do: nil

  @doc "The events a touch event leads to, and the new state."
  def event({:touch, :down, x, y}, _), do: {[], {:undecided, x, y}}
  # A hand on the screen is no finger.
  def event({:gesture, :palm}, _), do: {[], nil}
  def event(_, nil), do: {[], nil}

  def event({:touch, :move, x, y}, {:undecided, x0, y0} = state) do
    {dx, dy} = {abs(x - x0), abs(y - y0)}

    cond do
      max(dx, dy) < @still -> {[], state}
      dx > dy -> {[], {:swiping, x0}}
      true -> scroll(y, y0)
    end
  end

  def event({:touch, phase, _, y}, {:scrolling, from}) do
    {events, state} = scroll(y, from)
    {events, if(phase == :up, do: nil, else: state)}
  end

  def event({:touch, :up, x, y}, {:undecided, x0, y0} = state) do
    # The first news of a quick swipe may be its end.
    case event({:touch, :move, x, y}, state) do
      {[], {:undecided, _, _}} -> {[{:tap, x0, y0}], nil}
      {[], {:swiping, _} = swiping} -> event({:touch, :up, x, y}, swiping)
      {events, _} -> {events, nil}
    end
  end

  def event({:touch, :up, x, _}, {:swiping, x0}) do
    cond do
      x - x0 >= @swipe -> {[{:swipe, :right}], nil}
      x0 - x >= @swipe -> {[{:swipe, :left}], nil}
      true -> {[], nil}
    end
  end

  def event(_, state), do: {[], state}

  # What is under the finger moves with it: a finger going up scrolls down.
  defp scroll(y, from) do
    steps = div(abs(y - from), @step)
    {dir, sign} = if y < from, do: {:down, -1}, else: {:up, 1}
    {List.duplicate({:scroll, dir}, steps), {:scrolling, from + sign * steps * @step}}
  end
end
