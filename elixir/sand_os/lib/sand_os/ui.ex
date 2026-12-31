defmodule SandOS.UI do
  @moduledoc "Small helpers for building canvas commands."

  @compile {:no_warn_undefined, :sandos_display}

  @doc "0..99 as two digits: 7 -> \"07\"."
  def two_digits(n) when n < 10, do: "0" <> Integer.to_string(n)
  def two_digits(n), do: Integer.to_string(n)

  @ellipsis "…"

  @doc "Text width in pixels in `font`, as the display draws it."
  def text_width(text, font), do: :sandos_display.text_width(text, font)

  @doc """
  `text` cut to fit `width` pixels, ending in an ellipsis when cut.
  `measure` is `fn text -> pixels end` (the display's, by default).
  """
  def fit(text, font, width, measure \\ nil)

  def fit(text, font, width, nil) do
    if text_width(text, font) <= width do
      text
    else
      fits = :sandos_display.text_fit(text, font, max(0, width - text_width(@ellipsis, font)))
      :binary.part(text, 0, fits) <> @ellipsis
    end
  end

  def fit(text, _font, width, measure) do
    if measure.(text) <= width do
      text
    else
      cut(Enum.reverse(chars(text)), width, measure)
    end
  end

  # What comes from a phone may be cut off in the middle of a character.
  defp chars(text) do
    case :unicode.characters_to_list(text) do
      {_, good, _} -> good
      chars -> chars
    end
  end

  defp cut([], _width, _measure), do: @ellipsis

  defp cut([_ | rest] = rev, width, measure) do
    candidate = :unicode.characters_to_binary(Enum.reverse(rev)) <> @ellipsis
    if measure.(candidate) <= width, do: candidate, else: cut(rest, width, measure)
  end

  @doc """
  `text` broken into lines at spaces to fit `width` pixels, at most
  `max_lines` of them; the last ends in an ellipsis if text is left over.
  """
  def wrap(text, font, width, max_lines \\ 100, measure \\ nil) do
    measure = measure || fn t -> text_width(t, font) end
    words = for w <- :binary.split(text, " ", [:global]), w != "", do: w
    lines = lines(words, nil, [], width, measure)

    if length(lines) > max_lines do
      {keep, [last | more]} = Enum.split(lines, max_lines - 1)
      rest = Enum.join([last | more], " ")
      # Lines only break when the next word doesn't fit, so the rest never
      # fits on one line and fit/4 always cuts it.
      keep ++ [fit(rest, font, width, measure)]
    else
      lines
    end
  end

  defp lines([], nil, acc, _w, _m), do: Enum.reverse(acc)
  defp lines([], line, acc, _w, _m), do: Enum.reverse([line | acc])

  defp lines([word | rest], nil, acc, w, m) do
    if m.(word) <= w,
      do: lines(rest, word, acc, w, m),
      else: lines(rest, nil, [fit(word, nil, w, m) | acc], w, m)
  end

  defp lines([word | rest] = words, line, acc, w, m) do
    joined = line <> " " <> word
    if m.(joined) <= w, do: lines(rest, joined, acc, w, m), else: lines(words, nil, [line | acc], w, m)
  end
end
