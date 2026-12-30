defmodule SandOS.Alarm.Ring do
  @moduledoc "An alarm rings: up or back snoozes, down or select dismisses."
  use SandOS.App, name: "Alarm", popup: 4, low_power: true, swipe_back: false

  alias SandOS.UI.Color

  def init(_) do
    time = SandOS.Alarm.ringing()
    # Answered before this came up.
    if time == nil, do: send(self(), :alarm_over)
    {:ok, time}
  end

  def handle_info(:alarm_over, time) do
    send(self(), {:sandos_input, {:button, :back, :pressed}})
    {:ok, time}
  end

  def handle_info(_, time), do: {:ok, time}

  def handle_back(_) do
    SandOS.Alarm.snooze()
    :close
  end

  def handle_input({:button, :up, :pressed}, time) do
    SandOS.Alarm.snooze()
    {:close, time}
  end

  def handle_input({:button, button, :pressed}, time) when button in [:down, :select] do
    SandOS.Alarm.dismiss()
    {:close, time}
  end

  def handle_input(_, time), do: {:ok, time}

  def render(time), do: draw(time, SandOS.Display.size())

  def draw(nil, _), do: [{:fill, Color.black()}]

  def draw({h, m}, {w, height}) do
    {time, _} = SandOS.Time.clock({h, m, 0})

    [
      {:fill, Color.orange()},
      {:text, 0, 14, w - 10, "Snooze #{SandOS.Alarm.snooze_minutes()} min", :gothic_18_bold, Color.black(), :right},
      {:text, 0, 56, w, "Alarm", :gothic_28_bold, Color.black(), :center},
      {:text, 0, 88, w, time, :leco_60_numbers_am_pm, Color.white(), :center},
      {:text, 0, height - 38, w - 10, "Dismiss", :gothic_18_bold, Color.black(), :right}
    ]
  end
end
