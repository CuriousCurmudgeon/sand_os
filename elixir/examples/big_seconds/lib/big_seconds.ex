defmodule BigSeconds do
  @moduledoc "A watchface with ticking seconds, installed over the phone link."
  use SandOS.App, type: :watchface, name: "Big Seconds"

  alias SandOS.UI.Color

  def init(_) do
    :ok = SandOS.Time.subscribe(:second)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :second, now}, _), do: {:ok, now}
  def handle_info(_, now), do: {:ok, now}

  def render({date, {h, m, s}}) do
    {w, _} = SandOS.Display.size()
    hm = Enum.map_join([h, m], ":", &pad/1)
    weekday = date |> SandOS.Time.day_name() |> String.upcase() |> String.slice(0, 3)

    [
      {:fill, Color.islamic_green()},
      {:text, 0, 18, w, hm <> "  " <> weekday, :gothic_28_bold, Color.white(), :center},
      {:text, 0, 70, w, pad(s), :leco_60_numbers_am_pm, Color.yellow(), :center},
      {:rect, 20, 150, div((w - 40) * s, 59), 8, Color.yellow()},
      {:frame, 20, 150, w - 40, 8, Color.white()}
    ]
  end

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
end
