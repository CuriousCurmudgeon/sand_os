defmodule Stopwatch do
  @moduledoc "A stopwatch: select starts and stops, down resets."
  use SandOS.App, name: "Stopwatch", icon: :stopwatch

  alias SandOS.UI
  alias SandOS.UI.Color

  @tick_ms 100

  def init(_), do: {:ok, %{running: false, started: 0, elapsed: 0, timer: nil}}

  def handle_input({:button, :select, :pressed}, %{running: false} = s) do
    SandOS.Power.vibrate(:short)
    {:ok, %{s | running: true, started: now(), timer: tick()}}
  end

  def handle_input({:button, :select, :pressed}, %{running: true} = s) do
    :erlang.cancel_timer(s.timer)
    SandOS.Power.vibrate(:short)
    {:ok, %{s | running: false, elapsed: s.elapsed + now() - s.started, timer: nil}}
  end

  def handle_input({:button, :down, :pressed}, %{running: false} = s), do: {:ok, %{s | elapsed: 0}}
  def handle_input(_, s), do: {:ok, s}

  def handle_info(:tick, %{running: true} = s), do: {:ok, %{s | timer: tick()}}
  def handle_info(_, s), do: {:ok, s}

  def render(s) do
    {w, _h} = SandOS.Display.size()
    ms = if s.running, do: s.elapsed + now() - s.started, else: s.elapsed
    tenths = div(rem(ms, 1000), 100)
    secs = div(ms, 1000)
    text = UI.two_digits(div(secs, 60)) <> ":" <> UI.two_digits(rem(secs, 60))

    [
      {:fill, Color.black()},
      {:text, 0, 20, w, "Stopwatch", :gothic_24_bold, Color.orange(), :center},
      {:text, 0, 70, w, text, :leco_42_numbers, Color.white(), :center},
      {:text, 0, 120, w, "." <> Integer.to_string(tenths), :gothic_28_bold, Color.light_gray(),
       :center},
      {:text, 0, 190, w, if(s.running, do: "SELECT stops", else: "SELECT starts · DOWN resets"),
       :gothic_14, Color.dark_gray(), :center}
    ]
  end

  defp tick, do: :erlang.send_after(@tick_ms, self(), :tick)
  defp now, do: :erlang.monotonic_time(:millisecond)
end
