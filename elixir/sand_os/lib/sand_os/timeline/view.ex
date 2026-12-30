defmodule SandOS.Timeline.View do
  @moduledoc "Draws the timeline: a list of pins, one pin, a reminder. Pure, but for the width of text."

  alias SandOS.{Notify, Timeline, UI}
  alias SandOS.UI.Color

  @title_h 32
  @row_h 48
  @line_h 24

  @doc "The pins from the selected one's neighbours on, as many as fit."
  def list(pins, selected, now, offset, {w, h}) do
    rows = div(h - @title_h, @row_h)
    first = UI.Menu.first_row(selected, rows, length(pins))

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, @title_h - 2, Color.vivid_cerulean()},
      {:text, 0, 1, w, "Timeline", :gothic_24_bold, Color.white(), :center}
    ] ++
      (pins
       |> Enum.slice(first, rows)
       |> Enum.with_index()
       |> Enum.flat_map(fn {pin, row} ->
         row(pin, @title_h + row * @row_h, first + row == selected, now, offset, w)
       end))
  end

  defp row(pin, y, selected?, now, offset, w) do
    over? = Timeline.local_end(pin, offset) < now

    {bg, small, fg} =
      cond do
        selected? -> {Color.vivid_cerulean(), Color.white(), Color.white()}
        over? -> {Color.white(), Color.light_gray(), Color.light_gray()}
        true -> {Color.white(), Color.dark_gray(), Color.black()}
      end

    [
      {:rect, 0, y, w, @row_h, bg},
      {:text, 10, y + 1, w - 14, UI.fit(heading(pin, now, offset), :gothic_18, w - 18), :gothic_18, small, :left},
      {:text, 10, y + 18, w - 14, UI.fit(pin.title, :gothic_24_bold, w - 18), :gothic_24_bold, fg, :left}
    ]
  end

  @doc "When, and of which calendar: `Today 14:00 · Work`."
  def heading(pin, now, offset) do
    day(pin, now, offset) <> " " <> start(pin, offset) <> if(name = Map.get(pin, :calendar), do: " · " <> name, else: "")
  end

  @doc "One pin or reminder. `scroll` lines of its text are above the screen."
  def detail(item, scroll, now, offset, color, {w, h} = size) do
    lines = lines(item, w)

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 36, color},
      {:text, 6, 6, w - 12, day(item, now, offset) <> " " <> range(item, offset), :gothic_18_bold, Color.white(), :left}
    ] ++
      for {{text, font}, i} <- Enum.with_index(Enum.slice(lines, min(scroll, last(lines, size)), div(h - 40, @line_h) + 1)) do
        {:text, 6, 40 + i * @line_h, text, font, Color.black()}
      end
  end

  @doc "How far one can scroll."
  def last_scroll(item, {w, _} = size), do: last(lines(item, w), size)
  defp last(lines, {_, h}), do: max(0, length(lines) - div(h - 40, @line_h))

  defp lines(item, w) do
    Enum.flat_map([{item.title, :gothic_24_bold}, {item.location, :gothic_24}, {item.subtitle, :gothic_24}, {item.body, :gothic_24}, {calendar(item), :gothic_18}], fn
      {nil, _} -> []
      {text, font} -> Notify.View.wrap(text, font, w - 12)
    end)
  end

  defp calendar(item) do
    if name = Map.get(item, :calendar), do: "Calendar: " <> name
  end

  @doc "`Today`, `Tomorrow`, `Yesterday`, or like `Fri 2`."
  def day(item, now, offset) do
    start = Timeline.local_start(item, offset)

    case div(start, 86_400) - div(now, 86_400) do
      0 ->
        "Today"

      1 ->
        "Tomorrow"

      -1 ->
        "Yesterday"

      _ ->
        {{_, _, d} = date, _} = SandOS.Time.to_local(start, 0)
        :binary.part(SandOS.Time.day_name(date), 0, 3) <> " " <> Integer.to_string(d)
    end
  end

  defp start(%{all_day?: true}, _), do: "all day"
  defp start(item, offset), do: clock(Timeline.local_start(item, offset))

  @doc "From when to when: `14:00 - 15:30`."
  def range(%{all_day?: true}, _), do: "all day"
  def range(%{minutes: 0} = item, offset), do: start(item, offset)
  def range(item, offset), do: start(item, offset) <> " - " <> clock(Timeline.local_end(item, offset))

  defp clock(seconds) do
    minutes = div(rem(seconds, 86_400), 60)
    SandOS.Time.clock_text({div(minutes, 60), rem(minutes, 60), 0})
  end
end
