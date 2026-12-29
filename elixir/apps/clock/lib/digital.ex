defmodule Clock.Digital do
  @moduledoc "A digital watchface: big time, weekday and date."
  use SandOS.App, type: :watchface, name: "Digital"

  alias SandOS.UI
  alias SandOS.UI.Color

  def init(_arg) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :minute, now}, _), do: {:ok, now}
  def handle_info(_, now), do: {:ok, now}

  def render({{_y, mon, day} = date, {h, m, _s}}) do
    {w, _h} = SandOS.Display.size()
    time = UI.two_digits(h) <> ":" <> UI.two_digits(m)
    weekday = date |> SandOS.Time.day_name()
    month = SandOS.Time.month_name(mon)

    [
      {:fill, Color.black()},
      {:text, 0, 40, w, time, :leco_60_numbers_am_pm, Color.white(), :center},
      {:rect, 30, 118, w - 60, 2, Color.orange()},
      {:text, 0, 130, w, weekday, :gothic_28_bold, Color.orange(), :center},
      {:text, 0, 162, w, Integer.to_string(day) <> " " <> month, :gothic_24, Color.light_gray(),
       :center}
    ]
  end
end
