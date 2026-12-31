defmodule SandOS.UI.StatusBar do
  @moduledoc """
  The line at the top of a screen: the time in the middle, the battery at the
  right, and at the left, when so, quiet time and that the phone is away.
  `SandOS.UI.Header` has it above a title.
  """

  alias SandOS.UI.{Battery, Icon}

  @h 20
  @margin 8

  def height, do: @h

  @doc "Draws it in `color`, on what is there."
  def render(w, color), do: draw(SandOS.Status.get(), w, color)

  def draw(%{time: nil}, _w, _color), do: []

  def draw(status, w, color, clock \\ nil) do
    icons = if(status.quiet?, do: [:moon], else: []) ++ if(status.phone_away?, do: [:phone_away], else: [])

    [{:text, 0, -1, w, SandOS.Time.clock_text(status.time, clock), :gothic_18_bold, color, :center}] ++
      for({icon, i} <- Enum.with_index(icons), do: Icon.draw(icon, @margin + i * 20, 3, color, 16)) ++
      Battery.draw(status.battery, :always, w - @margin - 15, 5, color)
  end
end
