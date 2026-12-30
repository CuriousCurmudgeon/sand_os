defmodule SandOS.UI.TimePicker do
  @moduledoc """
  Sets a time of day: the hour, then the minutes. Up and Down held go on by
  themselves, Select goes on to the next, Back to the one before.

  An app keeps the picker while it is open and gives it its input, Back, and
  the message `{:time_picker, _}`.
  """

  alias SandOS.UI
  alias SandOS.UI.Color

  @hold_ms 400
  @repeat_ms 90

  @doc "`title` goes before what is set: `\"From: hour\"`."
  def new(time, title \\ nil), do: %{time: time, title: title, part: :hour, repeat: nil}

  @doc "`{:ok, picker}`, or `{:done, time}`."
  def input(p, {:button, dir, :pressed}) when dir in [:up, :down], do: {:ok, p |> stop() |> step(dir) |> repeat(dir, @hold_ms)}
  def input(p, {:button, dir, :released}) when dir in [:up, :down], do: {:ok, stop(p)}
  def input(%{part: :hour} = p, {:button, :select, :pressed}), do: {:ok, %{stop(p) | part: :minute}}
  def input(p, {:button, :select, :pressed}), do: {:done, stop(p).time}
  def input(p, {:tap, _, _}), do: input(p, {:button, :select, :pressed})
  # A finger moving up turns the number up.
  def input(p, {:scroll, dir}), do: {:ok, p |> stop() |> step(if(dir == :up, do: :down, else: :up))}
  def input(p, _), do: {:ok, p}

  @doc "`{:ok, picker}`, or `:close`: the time stays as it was."
  def back(%{part: :minute} = p), do: {:ok, %{stop(p) | part: :hour}}

  def back(p) do
    stop(p)
    :close
  end

  @doc "A button is still held. A late message changes nothing."
  def info(%{repeat: nil} = p, {:time_picker, _}), do: p
  def info(p, {:time_picker, dir}), do: p |> step(dir) |> repeat(dir, @repeat_ms)

  defp repeat(p, dir, ms), do: %{p | repeat: :erlang.send_after(ms, self(), {:time_picker, dir})}

  defp stop(%{repeat: nil} = p), do: p

  defp stop(p) do
    :erlang.cancel_timer(p.repeat)
    %{p | repeat: nil}
  end

  defp step(p, dir), do: %{p | time: change(p.time, p.part, if(dir == :up, do: 1, else: -1))}

  @doc "One up or down, around at the ends."
  def change({h, m}, :hour, by), do: {rem(h + by + 24, 24), m}
  def change({h, m}, :minute, by), do: {h, rem(m + by + 60, 60)}

  def render(%{time: {h, m}, part: part} = p, {w, height}) do
    half = div(w, 2)

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 30, Color.vivid_cerulean()},
      {:text, 0, 1, w, title(p), :gothic_24_bold, Color.white(), :center}
    ] ++
      number(UI.two_digits(h), 8, half - 16, part == :hour) ++
      number(UI.two_digits(m), half + 8, half - 16, part == :minute) ++
      [
        {:text, 0, 74, w, ":", :leco_60_numbers_am_pm, Color.black(), :center},
        {:text, 0, height - 34, w, "Select: " <> if(part == :hour, do: "minutes", else: "done"), :gothic_18,
         Color.dark_gray(), :center}
      ]
  end

  defp title(%{title: nil, part: :hour}), do: "Hour"
  defp title(%{title: nil}), do: "Minutes"
  defp title(%{title: title, part: :hour}), do: title <> ": hour"
  defp title(%{title: title}), do: title <> ": minutes"

  defp number(text, x, w, chosen?) do
    {bg, fg} = if chosen?, do: {Color.vivid_cerulean(), Color.white()}, else: {Color.white(), Color.black()}
    [{:rect, x, 66, w, 86, bg}, {:text, x, 74, w, text, :leco_60_numbers_am_pm, fg, :center}]
  end
end
