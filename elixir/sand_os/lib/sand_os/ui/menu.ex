defmodule SandOS.UI.Menu do
  @moduledoc """
  A vertical list menu: a header and rows, one highlighted, scrolled to
  keep it visible. Pure: `render/2` gives canvas commands, `move/3` the
  new selection. An item is its label, or `{label, value}` with the value at
  the right. `{:icon, icon, item}` has an icon (`SandOS.UI.Icon`) before it.

      menu = %{title: "Apps", items: ["System", "Stopwatch"], selected: 0}
      SandOS.UI.Menu.render(menu, {200, 228})
  """

  alias SandOS.UI.{Color, Header, Icon}

  # The status bar and the title: SandOS.UI.Header. Four rows fill the rest.
  @title_h 52
  @row_h 44

  def move(%{items: items, selected: i} = menu, :up, _), do: %{menu | selected: wrap(i - 1, length(items))}
  def move(%{items: items, selected: i} = menu, :down, _), do: %{menu | selected: wrap(i + 1, length(items))}

  @doc "As `move/3`, for a finger: stops at the ends."
  def scroll(%{selected: i} = menu, :up), do: %{menu | selected: max(0, i - 1)}
  def scroll(%{items: items, selected: i} = menu, :down), do: %{menu | selected: max(0, min(length(items) - 1, i + 1))}

  @doc "The menu with the row at height `y` selected, or nil where there is none."
  def tap(%{items: items, selected: selected} = menu, y, size) do
    rows = visible_rows(size)
    row = div(y - @title_h, @row_h)
    i = first_row(selected, rows, length(items)) + row
    if y >= @title_h and row < rows and i < length(items), do: %{menu | selected: i}
  end

  defp wrap(_i, 0), do: 0
  defp wrap(i, n), do: rem(i + n, n)

  @doc "How many rows fit under the title."
  def visible_rows({_w, h}), do: div(h - @title_h, @row_h)

  @doc "Index of the first row shown, keeping the selection in view."
  def first_row(selected, rows, count) do
    max(0, min(selected - div(rows - 1, 2), count - rows))
  end

  def render(%{title: title, items: items, selected: selected}, {w, h} = size) do
    rows = visible_rows(size)
    first = first_row(selected, rows, length(items))
    shown = items |> Enum.slice(first, rows)

    header = [{:fill, Color.white()} | Header.render(title, w)]

    body =
      shown
      |> Enum.with_index(first)
      |> Enum.flat_map(fn {label, i} ->
        y = @title_h + (i - first) * @row_h
        selected? = i == selected
        bg = if selected?, do: Color.vivid_cerulean(), else: Color.white()
        fg = if selected?, do: Color.white(), else: Color.black()
        [{:rect, 0, y, w, @row_h, bg} | row(label, 10, y, w, fg)]
      end)

    scroll =
      if length(items) > rows do
        bar_h = max(8, div((h - @title_h) * rows, length(items)))
        bar_y = @title_h + div((h - @title_h - bar_h) * first, max(1, length(items) - rows))
        [{:rect, w - 3, bar_y, 3, bar_h, Color.dark_gray()}]
      else
        []
      end

    header ++ body ++ scroll
  end

  defp row({:icon, icon, item}, x, y, w, fg), do: [Icon.draw(icon, x, y + 10, fg) | row(item, x + 34, y, w, fg)]

  defp row({label, value}, x, y, w, fg),
    do: row(label, x, y, w, fg) ++ [{:text, 10, y + 12, w - 18, value, :gothic_18, fg, :right}]

  defp row(label, x, y, _w, fg), do: [{:text, x, y + 8, label, :gothic_24_bold, fg}]
end
