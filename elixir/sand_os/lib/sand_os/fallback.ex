defmodule SandOS.Fallback do
  @moduledoc "The watchface used when the configured one keeps crashing."
  use SandOS.App, type: :watchface, name: "Fallback"
  alias SandOS.UI.Color

  def init(_) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :minute, time}, _), do: {:ok, time}
  def handle_info(_, time), do: {:ok, time}

  def render({_date, {h, m, _}}) do
    {w, _} = SandOS.Display.size()

    [
      {:fill, Color.black()},
      {:text, 0, 90, w, SandOS.UI.two_digits(h) <> ":" <> SandOS.UI.two_digits(m), :gothic_28_bold,
       Color.white(), :center}
    ]
  end
end
