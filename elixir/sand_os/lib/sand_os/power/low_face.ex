defmodule SandOS.Power.LowFace do
  @moduledoc "All that shows when the battery is almost empty: the time, and what to do."
  use SandOS.App, type: :watchface, name: "Low power"

  alias SandOS.Power.Warning
  alias SandOS.UI
  alias SandOS.UI.Color

  def init(_) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :minute, time}, _), do: {:ok, time}
  def handle_info(_, time), do: {:ok, time}

  def render(time), do: draw(time, SandOS.Display.size())

  def draw({_date, {h, m, _}}, {w, _}) do
    time = UI.two_digits(h) <> ":" <> UI.two_digits(m)

    [
      {:fill, Color.black()},
      {:text, 0, 40, w, time, :leco_60_numbers_am_pm, Color.white(), :center},
      {:text, 0, 176, w, "Charge the watch", :gothic_18, Color.light_gray(), :center}
      | Warning.outline(div(w, 2) - 32, 130, Color.red())
    ]
  end
end
