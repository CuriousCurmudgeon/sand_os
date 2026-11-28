defmodule Pos.Fallback do
  @moduledoc "The watchface used when the configured one keeps crashing."
  use Pos.App, type: :watchface, name: "Fallback"
  alias Pos.UI.Color

  def init(_) do
    :ok = Pos.Time.subscribe(:minute)
    {:ok, Pos.Time.now()}
  end

  def handle_info({:pos_time, :minute, time}, _), do: {:ok, time}
  def handle_info(_, time), do: {:ok, time}

  def render({_date, {h, m, _}}) do
    {w, _} = Pos.Display.size()

    [
      {:fill, Color.black()},
      {:text, 0, 90, w, Pos.UI.two_digits(h) <> ":" <> Pos.UI.two_digits(m), :gothic_28_bold,
       Color.white(), :center}
    ]
  end
end
