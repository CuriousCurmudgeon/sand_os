defmodule SandOS.SleepLog do
  @moduledoc """
  How well the watch slept, hour by hour: battery voltage, the part of the
  time in each idle state, and what woke it from deep sleep. For finding what
  drains the battery; the Hardware test app shows it.

  Kept in memory only, for the last #{48} hours: a restart clears it.
  """
  use GenServer

  @compile {:no_warn_undefined, :sandos_power}

  @max_rows 48
  @max_causes 6

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc """
  The rows, latest first; the first one is the hour under way. Each covers
  `minutes` until `time`. `split` is in thousandths of that time, lightest
  idle state first; `causes` has `{cause, wake-ups, ms out of deep sleep}`,
  the longest time first.
  """
  def rows, do: GenServer.call(__MODULE__, :rows)

  @doc "The part of the time in each idle state between two `:sandos_power.idle_times/0`."
  def split({up0, states0}, {up1, states1}) do
    span = max(1, up1 - up0)
    for {a, b} <- Enum.zip(states0, states1), do: min(1000, div((b - a) * 1000, span))
  end

  # Without CONFIG_CPU_IDLE.
  def split(_, _), do: [0]

  @doc "What was counted between two `:sandos_power.wakes/0`, the longest time first."
  def causes(from, to) do
    changes =
      for {cause, n1, ms1} <- to,
          {n0, ms0} = counted(from, cause),
          n1 > n0 or ms1 > ms0,
          do: {cause, n1 - n0, ms1 - ms0}

    Enum.sort(changes, fn {_, _, a}, {_, _, b} -> a >= b end)
  end

  defp counted(list, cause) do
    case List.keyfind(list, cause, 0) do
      {_, n, ms} -> {n, ms}
      nil -> {0, 0}
    end
  end

  @impl true
  def init(_) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, %{from: sample(), rows: []}}
  end

  @impl true
  def handle_call(:rows, _from, state),
    do: {:reply, [row(state.from, sample(), SandOS.Time.now()) | state.rows], state}

  @impl true
  def handle_info({:sandos_time, :minute, {_, {_, 0, _}} = time}, state) do
    to = sample()
    row = row(state.from, to, time)

    # Setting the clock sends this hour's tick again.
    if row.minutes < 1,
      do: {:noreply, state},
      else: {:noreply, %{from: to, rows: Enum.slice([row | state.rows], 0, @max_rows)}}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp sample, do: {:sandos_power.idle_times(), :sandos_power.wakes()}

  defp row({times0, wakes0}, {times1, wakes1}, time) do
    causes = causes(wakes0, wakes1)

    %{
      time: time,
      minutes: minutes(times0, times1),
      mv: Map.get(SandOS.Power.battery(), :millivolts, 0),
      split: split(times0, times1),
      wakes: Enum.sum(for {_, n, _} <- causes, do: n),
      causes: Enum.slice(causes, 0, @max_causes)
    }
  end

  defp minutes({up0, _}, {up1, _}), do: div(up1 - up0, 60_000)
  defp minutes(_, _), do: 60
end
