defmodule SandOS.QuietTime do
  @moduledoc """
  Quiet time: notifications, calls and reminders come in without vibration and
  light; alarms ring. By hand, or
  every day between two times. `SandOS.QuietTime.App` sets it.

  Set by hand it holds until turned off by hand, or, when that turned it off
  within the daily hours, until those are over.

  No process of its own: what is set is read from `SandOS.Storage`.
  """

  @key {:sand_os, :quiet_time}
  @default %{by_hand: nil, daily: false, from: {22, 0}, to: {7, 0}}

  @doc """
  What is set: `:daily`, with `:from` and `:to` as `{hour, minute}`, and
  `:by_hand`: `:on`, `{:off_until, seconds}` or nil.
  """
  def get, do: Map.merge(@default, SandOS.Storage.get(@key, %{}))

  def put(set) do
    :ok = SandOS.Storage.put(@key, set)
    SandOS.Status.refresh()
  end

  def on?, do: on?(get(), SandOS.Time.now())

  @doc "Turns it on or off by hand."
  def toggle, do: put(toggle(get(), SandOS.Time.now()))

  # Pure

  @doc "Another `:from` or `:to`: the daily hours are on then, also if turned off by hand for the old ones."
  def set_time(set, key, time) do
    by_hand = if set.by_hand == :on, do: :on
    Map.put(%{set | daily: true, by_hand: by_hand}, key, time)
  end

  def on?(%{by_hand: :on}, _now), do: true

  def on?(%{by_hand: {:off_until, until}} = set, now),
    do: seconds(now) >= until and daily?(set, now)

  def on?(set, now), do: daily?(set, now)

  def toggle(set, now) do
    cond do
      not on?(set, now) -> %{set | by_hand: :on}
      daily?(set, now) -> %{set | by_hand: {:off_until, seconds(now) + left(set.to, now)}}
      true -> %{set | by_hand: nil}
    end
  end

  defp daily?(%{daily: false}, _), do: false
  # The same time twice is the whole day.
  defp daily?(%{from: from, to: to}, {_, {h, m, _}}) do
    if from < to, do: {h, m} >= from and {h, m} < to, else: {h, m} >= from or {h, m} < to
  end

  # Seconds until it is next `time`.
  defp left({h, m}, {_, {h0, m0, s0}}) do
    left = (h - h0) * 3600 + (m - m0) * 60 - s0
    if left > 0, do: left, else: left + 86_400
  end

  defp seconds(now), do: :calendar.datetime_to_gregorian_seconds(now)
end
