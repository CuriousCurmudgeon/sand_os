defmodule SandOS.UI.Battery do
  @moduledoc "The battery for watchfaces: shown always, when low, or never, as the user set."

  alias SandOS.UI.Color

  @low 20
  @w 26
  @h 12

  @doc "Commands that draw it centered on `x`, its top at `y`, in `color`; red when low."
  def render(x, y, color), do: draw(SandOS.Power.battery(), SandOS.Settings.get(:battery), x, y, color)

  def draw(battery, setting, x, y, color) do
    if shown?(battery, setting) do
      percent = battery.percent
      color = if percent <= @low and not battery.charging, do: Color.red(), else: color
      left = x - div(@w, 2)

      [
        {:rect, left, y, @w, 2, color},
        {:rect, left, y + @h - 2, @w, 2, color},
        {:rect, left, y, 2, @h, color},
        {:rect, left + @w - 2, y, 2, @h, color},
        {:rect, left + @w, y + 3, 2, @h - 6, color},
        {:rect, left + 4, y + 4, max(1, div((@w - 8) * percent, 100)), @h - 8, color}
      ]
    else
      []
    end
  end

  def shown?(%{percent: nil}, _), do: false
  def shown?(_, :always), do: true
  def shown?(%{percent: percent}, :low), do: percent <= @low
  def shown?(_, _), do: false
end
