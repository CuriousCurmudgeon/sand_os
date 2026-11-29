defmodule Jira.Keys do
  @moduledoc """
  The app's AppMessage keys, numbered as the Pebble SDK numbers the
  `messageKeys` of jira_pebble's package.json: from 10000, in order. Keep
  the list in that order, so the original PebbleKit JS side still fits.
  """

  @names ~w(Error SprintName SprintDaysLeft SprintPoints ColumnTotal ColumnIndex ColumnName
            ColumnIssues ColumnCategory ColumnPoints RequestColumn ListColumn ListCount IssueIndex
            IssueKey IssueSummary IssueStatus IssueCategory IssuePriority IssueAssignee IssueUrgent
            IssueType IssueKind IssuePoints IssueEpic IssueStatusDays)a

  @first 10000

  @doc "The number of a key name."
  def key(name), do: @first + index(@names, name, 0)

  @doc "A message's numeric keys to names; unknown keys are dropped."
  def named(dict) do
    count = length(@names)

    for {k, v} <- dict, k >= @first, k < @first + count, into: %{} do
      {Enum.at(@names, k - @first), v}
    end
  end

  defp index([name | _], name, i), do: i
  defp index([_ | rest], name, i), do: index(rest, name, i + 1)
end
