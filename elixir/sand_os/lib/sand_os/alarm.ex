defmodule SandOS.Alarm do
  @moduledoc """
  Alarms: kept in `SandOS.Storage`, looked at on every minute tick, which the
  watchface wakes the watch for anyway. `SandOS.Alarm.App` is the screen to
  set them, `SandOS.Alarm.Ring` the one that shows when one rings.

  An alarm is `{id, {hour, minute}, days, on?}` with days one of `:once`,
  `:daily`, `:weekdays`, `:weekends` or a list of days, 1 for Monday to 7, in
  local time. One that rings `:once` is turned off when it does.

  It vibrates until answered, for at most 5 minutes; then it snoozes by
  itself, three times. A ringing or snoozed alarm is kept in flash too, so
  that it also rings after a reboot in between. One whose time came while the
  watch restarted rings late, by up to a quarter of an hour.
  """
  use GenServer

  @max 10
  @seen {:alarm, :seen}
  @snooze_min 10
  @ring_ms 5 * 60_000
  @vibrate_every_ms 3000
  @pattern [400, 200, 400, 200, 400]
  @max_unanswered 3
  # When the clock jumps ahead (time zone, summer time) alarms in the gap
  # still ring, unless it is longer than this: then the clock was just wrong.
  @catch_up_min 60
  # How late an alarm still rings after a start.
  @missed_min 15
  # Give the watchface time to come up after a boot.
  @first_look_ms 3000

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "All alarms, by time of day."
  def list, do: GenServer.call(__MODULE__, :list)

  @doc "Adds an alarm, turned on, or changes the one with this id. `{:error, :full}` after #{10}."
  def save(id, time, days, on \\ true), do: GenServer.call(__MODULE__, {:save, id, time, days, on})
  def delete(id), do: GenServer.call(__MODULE__, {:delete, id})

  @doc "The time of the alarm that rings, or nil. The caller is its screen: when it dies unanswered, another opens."
  def ringing, do: GenServer.call(__MODULE__, {:ringing, self()})

  def snooze, do: GenServer.cast(__MODULE__, :snooze)
  def dismiss, do: GenServer.cast(__MODULE__, :dismiss)

  def snooze_minutes, do: @snooze_min

  # Pure helpers. Minutes are counted since year 0, in local time.

  def minutes({date, {h, m, _}}), do: :calendar.date_to_gregorian_days(date) * 1440 + h * 60 + m

  @doc "Whether the alarm falls after minute `from`, up to and with `to`."
  def due?({_, _, _, false}, _from, _to), do: false

  def due?({_, {h, m}, days, true}, from, to) do
    today = div(to, 1440)
    # The day before too: the minutes looked at may go past midnight.
    Enum.any?([today, today - 1], fn day ->
      at = day * 1440 + h * 60 + m
      at > from and at <= to and on_day?(days, day)
    end)
  end

  defp on_day?(days, day) when days in [:once, :daily], do: day > 0
  defp on_day?(:weekdays, day), do: weekday(day) <= 5
  defp on_day?(:weekends, day), do: weekday(day) > 5
  defp on_day?(days, day) when is_list(days), do: weekday(day) in days

  @doc "Chosen days, by their name if they have one."
  def days([]), do: :once
  def days(days) when is_list(days) do
    case Enum.sort(days) do
      [1, 2, 3, 4, 5, 6, 7] -> :daily
      [1, 2, 3, 4, 5] -> :weekdays
      [6, 7] -> :weekends
      sorted -> sorted
    end
  end

  # 1 is Monday. Day 0 of the Gregorian count was a Saturday.
  defp weekday(day), do: rem(day + 5, 7) + 1

  @doc "Where to look from at minute `now`, having looked up to `last`."
  def from(last, now) when now - last > @catch_up_min, do: now - 1
  def from(last, now) when now < last, do: now
  def from(last, _now), do: last

  @doc """
  Where to look from after a start at minute `now`, when the alarms were last
  changed or rang at `seen`: those before that are done with.
  """
  def from_start(seen, now) when seen == nil or seen > now, do: now - 1
  def from_start(seen, now), do: max(seen, now - @missed_min)

  # Server

  @impl true
  def init(_) do
    :ok = SandOS.Time.subscribe(:minute)
    :erlang.send_after(@first_look_ms, self(), :first_look)

    {:ok,
     %{
       alarms: SandOS.Storage.get({:alarm, :list}, []),
       # {minute to ring at, {h, m}, times unanswered}, or nil
       pending: SandOS.Storage.get({:alarm, :pending}, nil),
       last: nil,
       ringing: false,
       timers: [],
       screen: nil
     }}
  end

  @impl true
  def handle_call(:list, _from, state), do: {:reply, state.alarms, state}

  def handle_call({:save, id, time, days, on}, _from, state) do
    others = without(state.alarms, id)

    if length(others) >= @max do
      {:reply, {:error, :full}, state}
    else
      id = id || 1 + Enum.reduce(others, 0, fn a, top -> max(elem(a, 0), top) end)
      alarms = Enum.sort_by([{id, time, days, on} | others], fn {id, time, _, _} -> {time, id} end)
      {:reply, :ok, keep_alarms(state, alarms)}
    end
  end

  def handle_call({:delete, id}, _from, state), do: {:reply, :ok, keep_alarms(state, without(state.alarms, id))}

  def handle_call({:ringing, pid}, _from, %{ringing: true} = state) do
    if state.screen, do: Process.demonitor(elem(state.screen, 1), [:flush])
    {_, time, _} = state.pending
    {:reply, time, %{state | screen: {pid, Process.monitor(pid)}}}
  end

  def handle_call({:ringing, _}, _from, state), do: {:reply, nil, state}

  @impl true
  def handle_cast(:snooze, %{ringing: true} = state) do
    {_, time, _} = state.pending
    IO.puts("sandos: alarm snoozed")
    {:noreply, state |> quiet() |> keep_pending({now() + @snooze_min, time, 0})}
  end

  def handle_cast(:dismiss, %{ringing: true} = state) do
    IO.puts("sandos: alarm dismissed")
    {:noreply, state |> quiet() |> keep_pending(nil)}
  end

  def handle_cast(_, state), do: {:noreply, state}

  @impl true
  def handle_info({:sandos_time, :minute, local}, %{last: last} = state) when last != nil,
    do: {:noreply, look(state, minutes(local))}

  def handle_info(:first_look, state) do
    now = now()
    # Rang when the watch went down: go on.
    {:noreply, look(%{state | last: from_start(SandOS.Storage.get(@seen), now)}, now)}
  end

  def handle_info(:vibrate, %{ringing: true} = state) do
    SandOS.Power.vibrate(@pattern)
    SandOS.Power.light_on()
    [_ | rest] = state.timers
    {:noreply, %{state | timers: [:erlang.send_after(@vibrate_every_ms, self(), :vibrate) | rest]}}
  end

  def handle_info(:unanswered, %{ringing: true} = state) do
    {_, time, times} = state.pending
    IO.puts("sandos: alarm not answered")
    pending = if times + 1 < @max_unanswered, do: {now() + @snooze_min, time, times + 1}, else: nil
    {screen, _} = state.screen || {nil, nil}
    if screen, do: send(screen, :alarm_over)
    {:noreply, state |> quiet() |> keep_pending(pending)}
  end

  # Something else came in front, such as a notification: the alarm goes first.
  def handle_info({:DOWN, ref, :process, _, _}, %{screen: {_, ref}} = state) do
    if state.ringing, do: :erlang.send_after(1000, self(), :show)
    {:noreply, %{state | screen: nil}}
  end

  def handle_info(:show, %{ringing: true, screen: nil} = state) do
    SandOS.Apps.open_async(SandOS.Alarm.Ring)
    {:noreply, state}
  end

  def handle_info(_, state), do: {:noreply, state}

  # The minute `now` came.
  defp look(state, now) do
    from = from(state.last, now)
    due = for a <- state.alarms, due?(a, from, now), do: a
    state = %{state | last: now}

    once = for {id, _, :once, _} <- due, do: id

    state =
      if once == [],
        do: state,
        else: keep_alarms(state, for({id, time, days, on} <- state.alarms, do: {id, time, days, on and id not in once}))

    cond do
      state.ringing -> state
      due != [] -> ring(state, {now, elem(hd(due), 1), 0})
      pending_due?(state.pending, now) -> ring(state, state.pending)
      true -> state
    end
  end

  @doc "Whether a snoozed or interrupted alarm rings at `now`. One long past does not."
  def pending_due?(nil, _), do: false
  def pending_due?({at, _, _}, now), do: at <= now and now - at <= @catch_up_min

  defp ring(state, {_, {h, m}, _} = pending) do
    IO.puts("sandos: alarm of #{h}:#{SandOS.UI.two_digits(m)} rings")
    SandOS.Apps.open_async(SandOS.Alarm.Ring)
    send(self(), :vibrate)
    stop = :erlang.send_after(@ring_ms, self(), :unanswered)
    keep_pending(%{state | ringing: true, timers: [nil, stop]}, pending)
  end

  defp quiet(state) do
    for timer <- state.timers, timer != nil, do: :erlang.cancel_timer(timer)
    SandOS.Power.vibrate([])
    %{state | ringing: false, timers: []}
  end

  defp keep_alarms(state, alarms) do
    SandOS.Storage.put({:alarm, :list}, alarms)
    SandOS.Storage.put(@seen, now())
    %{state | alarms: alarms}
  end

  defp keep_pending(state, pending) do
    if pending, do: SandOS.Storage.put({:alarm, :pending}, pending), else: SandOS.Storage.delete({:alarm, :pending})
    SandOS.Storage.put(@seen, now())
    %{state | pending: pending}
  end

  defp without(alarms, id), do: Enum.reject(alarms, fn a -> elem(a, 0) == id end)
  defp now, do: minutes(SandOS.Time.now())
end
