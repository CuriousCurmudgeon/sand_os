defmodule Jira do
  @moduledoc """
  Jira: the active sprint of one board, from the wrist. An Elixir port of
  the watch side of jira_pebble (`src/c/main.c`), which it follows closely:
  the same screens, layout, colors and messages.

  The phone side (PebbleKit JS in jira_pebble, or `tools/jira-phone.py`
  here) calls Jira and sends the sprint over AppMessage: the sprint, then
  each column. Opening a column asks for its issues (`RequestColumn`); they
  arrive as a count and then one message per issue.

  Screens: home (the columns), list (one column's issues), issue. Up and
  Down move or scroll, Select or a tap opens, Back goes up a screen.
  """
  use SandOS.App, name: "Jira", icon: :board, heap_kib: 96

  @compile {:no_warn_undefined, :sandos_display}

  import Jira.Keys, only: [key: 1]

  alias SandOS.UI
  alias SandOS.UI.Color

  @uuid SandOS.Phone.AppMessage.uuid("250203db-957c-4b1f-9116-075ea289d4c5")

  @max_issues 50
  @max_columns 12
  @header_h 26
  @column_row_h 40
  @issue_row_h 62
  @stripe_w 6
  @pad 6
  @badge 10
  @banner_h 36
  @margin 8
  @days_left_warning 2
  @scroll_step 40

  # Jira's status categories and issue kinds, as jira_pebble numbers them.
  @in_progress 1
  @done 2

  def uuid, do: @uuid

  def init(_) do
    :ok = SandOS.Phone.app_subscribe(@uuid)
    # Told again whenever the phone connects: a phone that comes later
    # would otherwise never send the sprint.
    :ok = SandOS.Phone.subscribe()
    SandOS.Phone.app_started(@uuid)

    {:ok,
     %{
       screen: :home,
       sprint: nil,
       message: nil,
       column_total: 0,
       columns: %{},
       home_sel: 0,
       list: nil,
       list_sel: 0,
       scroll: 0
     }}
  end

  # ---- Messages from the phone (inbox_received_handler) --------------------

  def handle_info({:sandos_app_message, dict}, s), do: {:ok, receive_message(Jira.Keys.named(dict), s)}

  def handle_info({:sandos_phone, :connected}, s) do
    SandOS.Phone.app_started(@uuid)
    {:ok, s}
  end

  def handle_info(_, s), do: {:ok, s}

  @doc false
  def receive_message(%{Error: text}, s),
    do: %{s | message: text, sprint: nil, screen: :home, list: nil}

  def receive_message(%{SprintName: name} = m, s) do
    sprint = %{name: name, points: Map.get(m, :SprintPoints, ""), days_left: int(m, :SprintDaysLeft)}
    # A reloaded sprint replaces any list taken from the old one.
    %{s | sprint: sprint, message: nil, column_total: int(m, :ColumnTotal), columns: %{},
          screen: :home, list: nil}
  end

  def receive_message(%{ColumnIndex: i} = m, s) do
    if i >= 0 and i < @max_columns and i < s.column_total do
      column = %{
        name: Map.get(m, :ColumnName, ""),
        issues: int(m, :ColumnIssues),
        category: int(m, :ColumnCategory),
        points: Map.get(m, :ColumnPoints, "")
      }

      %{s | columns: Map.put(s.columns, i, column)}
    else
      s
    end
  end

  def receive_message(%{ListColumn: c} = m, %{list: %{column: c}} = s),
    do: %{s | list: %{s.list | total: int(m, :ListCount), issues: %{}}}

  def receive_message(%{IssueIndex: i} = m, %{list: %{total: total}} = s)
      when total >= 0 and i >= 0 and i < @max_issues do
    issue = %{
      key: Map.get(m, :IssueKey, ""),
      summary: Map.get(m, :IssueSummary, ""),
      status: Map.get(m, :IssueStatus, ""),
      priority: Map.get(m, :IssuePriority, ""),
      assignee: Map.get(m, :IssueAssignee, ""),
      category: int(m, :IssueCategory),
      urgent: int(m, :IssueUrgent) != 0,
      type: Map.get(m, :IssueType, ""),
      points: Map.get(m, :IssuePoints, ""),
      epic: Map.get(m, :IssueEpic, ""),
      kind: int(m, :IssueKind),
      status_days: Map.get(m, :IssueStatusDays, -1)
    }

    %{s | list: %{s.list | issues: Map.put(s.list.issues, i, issue)}}
  end

  def receive_message(_, s), do: s

  defp int(m, k), do: Map.get(m, k, 0)

  # ---- Buttons and touch ----------------------------------------------------

  def handle_input({:button, button, :pressed}, s), do: {:ok, press(button, s)}
  def handle_input({:scroll, dir}, s), do: {:ok, press(dir, s)}
  def handle_input({:tap, _x, y}, s), do: {:ok, tap(y, s, SandOS.Display.size())}
  def handle_input(_, s), do: {:ok, s}

  def handle_back(%{screen: :issue} = s), do: {:ok, %{s | screen: :list}}
  def handle_back(%{screen: :list} = s), do: {:ok, %{s | screen: :home, list: nil}}
  def handle_back(_), do: :close

  defp press(:up, %{screen: :home} = s), do: %{s | home_sel: max(s.home_sel - 1, 0)}
  defp press(:down, %{screen: :home} = s),
    do: %{s | home_sel: min(s.home_sel + 1, max(map_size(s.columns) - 1, 0))}

  # The menu takes no clicks while a message hides it.
  defp press(:select, %{screen: :home, sprint: sprint} = s) when sprint != nil do
    if Map.has_key?(s.columns, s.home_sel) do
      SandOS.Phone.app_send(@uuid, %{key(:RequestColumn) => s.home_sel})
      %{s | screen: :list, list: %{column: s.home_sel, total: -1, issues: %{}}, list_sel: 0}
    else
      s
    end
  end

  defp press(:up, %{screen: :list} = s), do: %{s | list_sel: max(s.list_sel - 1, 0)}
  defp press(:down, %{screen: :list} = s),
    do: %{s | list_sel: min(s.list_sel + 1, max(map_size(s.list.issues) - 1, 0))}

  defp press(:select, %{screen: :list} = s) do
    if Map.has_key?(s.list.issues, s.list_sel), do: %{s | screen: :issue, scroll: 0}, else: s
  end

  defp press(:up, %{screen: :issue} = s), do: %{s | scroll: max(s.scroll - @scroll_step, 0)}
  defp press(:down, %{screen: :issue} = s), do: %{s | scroll: s.scroll + @scroll_step}
  defp press(_, s), do: s

  # A tap opens the row under it, if there is one.
  defp tap(y, s, _) when y < @header_h, do: s

  defp tap(y, %{screen: :home, sprint: sprint} = s, size) when sprint != nil do
    i = row_at(y, s.home_sel, @column_row_h, size)
    if Map.has_key?(s.columns, i), do: press(:select, %{s | home_sel: i}), else: s
  end

  defp tap(y, %{screen: :list} = s, size) do
    i = row_at(y, s.list_sel, @issue_row_h, size)
    if Map.has_key?(s.list.issues, i), do: press(:select, %{s | list_sel: i}), else: s
  end

  defp tap(_, s, _), do: s

  # ---- Drawing ---------------------------------------------------------------

  def render(%{screen: :home} = s), do: render_home(s, SandOS.Display.size())
  def render(%{screen: :list} = s), do: render_list(s, SandOS.Display.size())
  def render(%{screen: :issue} = s), do: render_issue(s, SandOS.Display.size())

  # Home: a colored bar with the sprint's points (or its name) and the days
  # left, then the board's columns.
  defp render_home(s, {w, h}) do
    sprint = s.sprint
    ending = sprint != nil and sprint.days_left <= @days_left_warning
    header = if ending, do: dark_candy_apple_red(), else: cobalt_blue()
    days_w = 60

    title =
      cond do
        sprint == nil -> "Sprint"
        sprint.points != "" -> sprint.points <> " pts done"
        true -> sprint.name
      end

    days =
      cond do
        sprint == nil -> nil
        sprint.days_left > 0 -> Integer.to_string(sprint.days_left) <> "d left"
        sprint.days_left == 0 -> "Today"
        true -> "Ended"
      end

    head = [
      {:fill, Color.white()},
      {:rect, 0, 0, w, @header_h, header},
      {:text, @margin, 2, UI.fit(title, :gothic_18_bold, w - days_w - @margin), :gothic_18_bold,
       Color.white()}
    ]

    head = if days, do: head ++ [{:text, w - days_w, 2, days_w - @margin, days, :gothic_18_bold, Color.white(), :right}], else: head

    if sprint == nil do
      head ++ message(s.message || "Loading...", w)
    else
      rows = for i <- :lists.seq(0, map_size(s.columns) - 1), do: {i, s.columns[i]}
      head ++ menu(rows, s.home_sel, @column_row_h, {w, h}, &column_row/5)
    end
  end

  defp column_row(column, y, w, h, highlighted) do
    left = @stripe_w + @pad
    width = w - left - @pad
    count = Integer.to_string(column.issues)
    count_w = UI.text_width(count, :gothic_28_bold) + @pad

    {points, right_w} =
      if column.points != "" do
        text = column.points <> " pts"

        {[{:text, left, y + 8, width - count_w, text, :gothic_18, dim(highlighted), :right}],
         count_w + UI.text_width(text, :gothic_18) + @pad}
      else
        {[], count_w}
      end

    [{:rect, 0, y, @stripe_w, h, category_color(column.category)},
     {:text, left, y - 2, width, count, :gothic_28_bold, ink(highlighted), :right}] ++
      points ++
      [{:text, left, y + 1, UI.fit(column.name, :gothic_24_bold, width - right_w), :gothic_24_bold,
        ink(highlighted)}]
  end

  # List: one column's issues.
  defp render_list(s, {w, h}) do
    column = Map.get(s.columns, s.list.column, %{name: "", category: 0})
    total = s.list.total
    title = if total < 0, do: column.name, else: column.name <> " · " <> Integer.to_string(total)

    head = [
      {:fill, Color.white()},
      {:rect, 0, 0, w, @header_h, category_dark_color(column.category)},
      {:text, 0, 2, w, UI.fit(title, :gothic_18_bold, w - 2 * @margin), :gothic_18_bold,
       Color.white(), :center}
    ]

    if map_size(s.list.issues) == 0 do
      head ++ message(if(total == 0, do: "Nothing here.", else: "Loading..."), w)
    else
      rows = for i <- :lists.seq(0, map_size(s.list.issues) - 1), do: {i, s.list.issues[i]}
      head ++ menu(rows, s.list_sel, @issue_row_h, {w, h}, &issue_row/5)
    end
  end

  defp issue_row(issue, y, w, h, highlighted) do
    left = @stripe_w + @pad
    width = w - left - @pad
    key_left = left + @badge + 4
    line_w = width - @badge - 4
    key_w = UI.text_width(issue.key, :gothic_18_bold) + @pad

    {days, used} =
      if issue.status_days >= 0 do
        text = if issue.status_days == 0, do: "<1d", else: Integer.to_string(issue.status_days) <> "d"
        {[{:text, key_left + key_w, y, text, :gothic_18, ink(highlighted)}],
         key_w + UI.text_width(text, :gothic_18) + @pad}
      else
        {[], key_w}
      end

    # The assignee's full name, or a short one if the full one doesn't fit.
    room = line_w - used
    assignee = if issue.assignee == "", do: "Unassigned", else: issue.assignee
    assignee = if UI.text_width(assignee, :gothic_18) > room, do: short_name(assignee), else: assignee

    summary =
      issue.summary
      |> UI.wrap(:gothic_18, width, 2)
      |> Enum.with_index()
      |> Enum.map(fn {line, i} -> {:text, left, y + 19 + i * 20, line, :gothic_18, ink(highlighted)} end)

    badge = [{:rect, left, y + 6, @badge, @badge, kind_color(issue.kind)}] ++
      if(highlighted, do: [{:frame, left, y + 6, @badge, @badge, Color.white()}], else: [])

    [{:rect, 0, y, @stripe_w, h, stripe_color(issue)}] ++
      badge ++
      [{:text, key_left, y, UI.fit(issue.key, :gothic_18_bold, line_w), :gothic_18_bold, ink(highlighted)}] ++
      days ++
      [{:text, key_left + used, y, room, UI.fit(assignee, :gothic_18, room), :gothic_18, dim(highlighted), :right}] ++
      summary
  end

  # Issue: the status in a colored banner; below it, scrolling, the key and
  # type, the summary, the epic and the details.
  defp render_issue(s, {w, h}) do
    issue = s.list.issues[s.list_sel]
    width = w - 2 * @margin

    progress = progress(issue)
    details =
      (if(progress != "", do: [progress], else: []) ++
         ["Priority: " <> if(issue.priority == "", do: "None", else: issue.priority),
          if(issue.assignee == "", do: "Unassigned", else: issue.assignee)])
      |> Enum.flat_map(&UI.wrap(&1, :gothic_18, width))

    summary = UI.wrap(issue.summary, :gothic_24_bold, width)
    epic = if issue.epic == "", do: [], else: UI.wrap("Epic: " <> issue.epic, :gothic_18_bold, width)

    # Content top-down, at offsets from the top of the scrolled area.
    {blocks, bottom} =
      stack([{summary, :gothic_24_bold, Color.black(), 26}, {epic, :gothic_18_bold, Color.purple(), 4},
             {details, :gothic_18, Color.dark_gray(), 4}])

    view_h = h - @banner_h
    scroll = min(s.scroll, max(bottom + @margin - view_h, 0))
    top = @banner_h - scroll

    [{:fill, Color.white()},
     {:clip, 0, @banner_h, w, view_h},
     {:text, @margin, top + 2, issue.key, :gothic_18_bold, Color.dark_gray()},
     {:text, @margin, top + 2, width, issue.type, :gothic_18_bold, kind_color(issue.kind), :right}] ++
      Enum.map(blocks, fn {x, y, text, font, color} -> {:text, x, top + y, text, font, color} end) ++
      [{:clip, :none},
       {:rect, 0, 0, w, @banner_h, banner_color(issue)},
       {:text, 0, 4, w, UI.fit(issue.status, :gothic_24_bold, width), :gothic_24_bold, Color.white(), :center}]
  end

  # Lays out blocks of lines one under another, each `gap` below the last.
  defp stack(blocks) do
    Enum.reduce(blocks, {[], 0}, fn
      {[], _font, _color, _gap}, acc ->
        acc

      {lines, font, color, gap}, {out, y} ->
        line_h = :sandos_display.font_height(font) + 2
        y = y + gap
        texts = lines |> Enum.with_index() |> Enum.map(fn {l, i} -> {@margin, y + i * line_h, l, font, color} end)
        {out ++ texts, y + length(lines) * line_h}
    end)
  end

  # "3 points · 6 days in status"
  defp progress(issue) do
    points =
      cond do
        issue.points == "" -> ""
        issue.points == "1" -> "1 point"
        true -> issue.points <> " points"
      end

    days =
      cond do
        issue.status_days == 0 -> "Under a day in status"
        issue.status_days == 1 -> "1 day in status"
        issue.status_days > 0 -> Integer.to_string(issue.status_days) <> " days in status"
        true -> ""
      end

    Enum.join(Enum.reject([points, days], &(&1 == "")), " · ")
  end

  # A scrolling menu of fixed-height rows under the header, the selected row
  # highlighted and kept in view.
  defp menu(rows, selected, row_h, {w, h}, draw_row) do
    visible = visible_rows(row_h, h)
    first = first_row(selected, visible)

    commands =
      rows
      |> Enum.drop(first)
      |> Enum.take(visible + 1)
      |> Enum.flat_map(fn {i, item} ->
        y = @header_h + (i - first) * row_h
        highlighted = i == selected
        bg = if highlighted, do: [{:rect, 0, y, w, row_h, Color.oxford_blue()}], else: []

        bg ++ draw_row.(item, y, w, row_h, highlighted) ++
          [{:line, @stripe_w, y + row_h - 1, w, y + row_h - 1, Color.light_gray()}]
      end)

    [{:clip, 0, @header_h, w, h - @header_h}] ++ commands ++ [{:clip, :none}]
  end

  defp visible_rows(row_h, h), do: div(h - @header_h, row_h)
  defp first_row(selected, visible), do: max(selected - visible + 1, 0)

  defp row_at(y, selected, row_h, {_, h}),
    do: first_row(selected, visible_rows(row_h, h)) + div(y - @header_h, row_h)

  defp message(text, w) do
    text
    |> UI.wrap(:gothic_24_bold, w - 2 * @margin)
    |> Enum.with_index()
    |> Enum.map(fn {line, i} -> {:text, 0, @header_h + 40 + i * 26, w, line, :gothic_24_bold, Color.black(), :center} end)
  end

  @doc "\"Ada Lovelace\" -> \"Ada L.\"; one word stays as it is."
  def short_name(name) do
    case :binary.split(name, " ", [:global]) do
      [first | [_ | _] = rest] ->
        last = List.last(rest)
        if last == "", do: name, else: first <> " " <> binary_part(last, 0, 1) <> "."

      _ ->
        name
    end
  end

  # ---- Colors, as jira_pebble picks them --------------------------------------

  defp ink(true), do: Color.white()
  defp ink(false), do: Color.black()
  defp dim(true), do: Color.light_gray()
  defp dim(false), do: Color.dark_gray()

  defp category_color(@in_progress), do: Color.vivid_cerulean()
  defp category_color(@done), do: Color.islamic_green()
  defp category_color(_), do: Color.light_gray()

  defp category_dark_color(@in_progress), do: cobalt_blue()
  defp category_dark_color(@done), do: Color.islamic_green()
  defp category_dark_color(_), do: Color.dark_gray()

  defp stripe_color(%{urgent: true}), do: Color.red()
  defp stripe_color(issue), do: category_color(issue.category)

  defp banner_color(%{urgent: true}), do: dark_candy_apple_red()
  defp banner_color(issue), do: category_dark_color(issue.category)

  # Story, bug, task, subtask, epic.
  defp kind_color(1), do: Color.islamic_green()
  defp kind_color(2), do: Color.red()
  defp kind_color(3), do: Color.rgb(0, 1, 3)
  defp kind_color(4), do: Color.vivid_cerulean()
  defp kind_color(5), do: Color.purple()
  defp kind_color(_), do: Color.dark_gray()

  defp cobalt_blue, do: Color.rgb(0, 1, 2)
  defp dark_candy_apple_red, do: Color.rgb(2, 0, 0)

end
