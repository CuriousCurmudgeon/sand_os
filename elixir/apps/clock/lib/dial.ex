defmodule Clock.Dial do
  @moduledoc "An analog watchface with all twelve numbers and broad hands."
  use SandOS.App, type: :watchface, name: "Dial"

  alias SandOS.UI.Color

  def init(_arg) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :minute, now}, _), do: {:ok, now}
  def handle_info(_, now), do: {:ok, now}

  def render(now), do: draw(now, SandOS.Display.size())

  def draw({_date, {h, m, _s}}, {w, height}) do
    {cx, cy} = {div(w, 2), div(height, 2)}
    # The numbers stand along the edge of the screen, not in a circle.
    {rx, ry} = {cx - 18, cy - 18}

    numbers =
      for n <- 1..12 do
        {sin, cos} = direction(n * 30)
        # Stretched until it meets the edge.
        k = 1 / max(abs(sin), abs(cos))
        {x, y} = {cx + round(rx * sin * min(k, 1.2)), cy - round(ry * cos * min(k, 1.2))}
        {:text, x - 20, y - 16, 40, Integer.to_string(n), :gothic_28_bold, Color.black(), :center}
      end

    [{:fill, Color.white()}] ++
      numbers ++
      hand(cx, cy, 48, rem(h, 12) * 30 + div(m, 2), 10, Color.black()) ++
      hand(cx, cy, 74, m * 6, 6, Color.black()) ++
      [{:circle, cx, cy, 8, Color.black()}, {:circle, cx, cy, 3, Color.red()}]
  end

  defp hand(cx, cy, len, deg, width, color) do
    {sin, cos} = direction(deg)
    [{:line, cx, cy, cx + round(len * sin), cy - round(len * cos), color, width}]
  end

  # Clockwise from 12.
  defp direction(deg) do
    rad = deg * :math.pi() / 180
    {:math.sin(rad), :math.cos(rad)}
  end
end
