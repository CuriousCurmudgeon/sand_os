defmodule SandOS.Notify.View do
  @moduledoc """
  Draws one notification: the app's icon and who, in a header of the app's
  colour, then the app and the wrapped text.
  """

  alias SandOS.Notify.Look
  alias SandOS.UI.{Color, Icon}

  @top 40
  @line_h 24

  def render(item, scroll, {w, h}) do
    {title, _, _} = SandOS.Notify.summary(item)
    lines = lines(item, w)
    {icon, color} = Look.of(item)
    title = SandOS.UI.fit(title, :gothic_28_bold, w - 42)

    header = [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 36, color},
      Icon.draw(icon, 6, 6, Look.on(color)),
      {:text, 36, 2, w - 42, title, :gothic_28_bold, Look.on(color), :left}
    ]

    {body_cmds, _} =
      Enum.reduce(Enum.slice(lines, scroll, 99), {[], @top}, fn {text, font}, {acc, y} ->
        if y > h, do: {acc, y}, else: {[{:text, 6, y, text, font, Color.black()} | acc], y + @line_h}
      end)

    header ++ Enum.reverse(body_cmds)
  end

  @doc "The line to start at after scrolling one `:up` or `:down`: not past the last."
  def scroll(_item, scroll, :up, _size), do: max(0, scroll - 1)

  def scroll(item, scroll, :down, {w, h}) do
    fit = div(h - @top, @line_h)
    max(0, min(scroll + 1, length(lines(item, w)) - fit))
  end

  defp lines(item, w) do
    {title, subtitle, body} = SandOS.Notify.summary(item)
    app = Map.get(item.attributes, :app)

    if(app && app != title, do: [{app, :gothic_18}], else: []) ++
      wrap(subtitle || "", :gothic_24_bold, w - 12) ++ wrap(body || "", :gothic_24, w - 12)
  end

  @doc """
  When it came, in a word: `"now"`, `"5 min"`, today's `"14:05"`, else
  `"Mon 28"`. Both times in UTC seconds, `offset` the local time's.
  """
  def time(timestamp, now, offset) do
    {today, _} = SandOS.Time.to_local(now, offset)
    {{_, _, d} = date, {h, m, _}} = SandOS.Time.to_local(timestamp, offset)

    cond do
      now - timestamp in 0..59 -> "now"
      now - timestamp in 60..3599 -> Integer.to_string(div(now - timestamp, 60)) <> " min"
      date == today -> SandOS.Time.clock_text({h, m, 0})
      true -> :binary.part(SandOS.Time.day_name(date), 0, 3) <> " " <> Integer.to_string(d)
    end
  end

  @doc """
  Splits text into lines that fit `width` pixels in `font`: at spaces, and
  within what has none for longer than a line, such as a row of emoji.
  """
  def wrap("", _font, _width), do: []

  def wrap(text, font, width) do
    words = Enum.flat_map(:binary.split(text, [" ", "\n"], [:global]), &pieces(&1, font, width))

    {lines, current} =
      Enum.reduce(words, {[], ""}, fn word, {lines, current} ->
        candidate = if current == "", do: word, else: current <> " " <> word

        cond do
          current == "" -> {lines, word}
          SandOS.Display.text_width(candidate, font) <= width -> {lines, candidate}
          true -> {[current | lines], word}
        end
      end)

    for line <- Enum.reverse([current | lines]), do: {line, font}
  end

  defp pieces(word, font, width) do
    case SandOS.Display.text_fit(word, font, width) do
      fits when fits == 0 or fits == byte_size(word) ->
        [word]

      fits ->
        <<piece::binary-size(fits), rest::binary>> = word
        [piece | pieces(rest, font, width)]
    end
  end
end
