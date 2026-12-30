defmodule Clock.Analog do
  @moduledoc "An analog watchface: ticks, hour and minute hands, the date."
  use SandOS.App, type: :watchface, name: "Analog"

  alias SandOS.UI.Color

  def init(_arg) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :minute, now}, _), do: {:ok, now}
  def handle_info(_, now), do: {:ok, now}

  def render({{_y, _mon, day}, {h, m, _s}}) do
    {w, height} = SandOS.Display.size()
    cx = div(w, 2)
    cy = div(height, 2)
    r = min(cx, cy) - 4

    ticks =
      for i <- 0..11 do
        {x0, y0} = point(cx, cy, r - if(rem(i, 3) == 0, do: 14, else: 8), i * 30)
        {x1, y1} = point(cx, cy, r, i * 30)
        width = if rem(i, 3) == 0, do: 4, else: 2
        {:line, x0, y0, x1, y1, Color.light_gray(), width}
      end

    hour_angle = rem(h, 12) * 30 + div(m, 2)
    minute_angle = m * 6
    {hx, hy} = point(cx, cy, div(r * 5, 10), hour_angle)
    {mx, my} = point(cx, cy, div(r * 8, 10), minute_angle)

    [{:fill, Color.oxford_blue()}] ++
      ticks ++
      [
        {:rect, cx + div(r, 2) - 14, cy - 12, 28, 24, Color.white()},
        {:text, cx + div(r, 2) - 14, cy - 13, 28, Integer.to_string(day), :gothic_18_bold,
         Color.black(), :center},
        {:line, cx, cy, hx, hy, Color.white(), 6},
        {:line, cx, cy, mx, my, Color.orange(), 4},
        {:circle, cx, cy, 5, Color.orange()}
      ] ++ SandOS.UI.Battery.render(16, 6, Color.light_gray())
  end

  # The point at `len` from the center, `deg` degrees clockwise from 12.
  defp point(cx, cy, len, deg) do
    rad = deg * :math.pi() / 180
    {cx + round(len * :math.sin(rad)), cy - round(len * :math.cos(rad))}
  end
end
