defmodule SandOS.Time do
  @moduledoc """
  Wall clock time and ticks.

  Processes subscribe to `:minute` or `:second` ticks and receive
  `{:sandos_time, unit, local_datetime}`. Ticks come from the kernel's wall
  clock work (`:sandos_time` NIFs): the watch wakes once per boundary, never
  polls. Second ticks only run while someone wants them.

  Local time is UTC plus an offset in seconds, which the phone sets. It is
  kept across reboots, as the RTC keeps UTC.
  """
  use GenServer

  @compile {:no_warn_undefined, :sandos_time}

  @units %{second: 1, minute: 60}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "Subscribes the caller to `:minute` or `:second` ticks."
  def subscribe(unit) when unit in [:minute, :second],
    do: GenServer.call(__MODULE__, {:subscribe, unit, self()})

  def unsubscribe(unit), do: GenServer.call(__MODULE__, {:unsubscribe, unit, self()})

  @doc "Local time as `{{y, m, d}, {h, min, s}}`."
  def now, do: GenServer.call(__MODULE__, :now)

  def utc_offset, do: GenServer.call(__MODULE__, :utc_offset)
  def set_utc_offset(seconds), do: GenServer.call(__MODULE__, {:set_utc_offset, seconds})

  @doc "Sets the wall clock (and the RTC) to UTC seconds since the epoch."
  def set_utc(seconds), do: GenServer.call(__MODULE__, {:set_utc, seconds})

  # Pure helpers, used by watchfaces.

  @days ~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday)
  @months ~w(January February March April May June July August September October November December)

  def day_name({y, m, d}), do: Enum.at(@days, :calendar.day_of_the_week(y, m, d) - 1)
  def month_name(m), do: Enum.at(@months, m - 1)

  @doc """
  The time as the user set it to read: `{"17:05", ""}`, or `{"5:05", "PM"}`.
  """
  def clock({h, m, _s}, format \\ nil) do
    minutes = SandOS.UI.two_digits(m)

    case format || SandOS.Settings.get(:clock) do
      :h24 -> {SandOS.UI.two_digits(h) <> ":" <> minutes, ""}
      :h12 -> {Integer.to_string(rem(h + 11, 12) + 1) <> ":" <> minutes, if(h < 12, do: "AM", else: "PM")}
    end
  end

  @doc ~s(The same in one piece: `"17:05"` or `"5:05 PM"`.)
  def clock_text(time, format \\ nil) do
    case clock(time, format) do
      {time, ""} -> time
      {time, half} -> time <> " " <> half
    end
  end

  def to_local(utc_seconds, offset),
    do: :calendar.system_time_to_universal_time(utc_seconds + offset, :second)

  # Server

  @impl true
  def init(_) do
    :ok = :sandos_time.start_ticks(@units.minute)
    subs = %{second: kept(:second), minute: kept(:minute)}
    if map_size(subs.second) > 0, do: :sandos_time.start_ticks(@units.second)
    {:ok, %{offset: SandOS.Storage.get(:utc_offset, 0), subs: subs}}
  end

  @impl true
  def handle_call({:subscribe, unit, pid}, _from, state) do
    subs = state.subs[unit]

    state =
      if Map.has_key?(subs, pid) do
        state
      else
        ref = Process.monitor(pid)
        if unit == :second and map_size(subs) == 0, do: :sandos_time.start_ticks(@units.second)
        put_in_subs(state, unit, Map.put(subs, pid, ref))
      end

    {:reply, :ok, state}
  end

  def handle_call({:unsubscribe, unit, pid}, _from, state) do
    {:reply, :ok, drop(state, unit, pid)}
  end

  def handle_call(:now, _from, state) do
    {:reply, to_local(div(:sandos_time.utc_ms(), 1000), state.offset), state}
  end

  def handle_call(:utc_offset, _from, state), do: {:reply, state.offset, state}

  def handle_call({:set_utc_offset, offset}, _from, state) do
    if offset != state.offset, do: SandOS.Storage.put(:utc_offset, offset)
    state = %{state | offset: offset}
    notify_minute(state)
    {:reply, :ok, state}
  end

  def handle_call({:set_utc, seconds}, _from, state) do
    :ok = :sandos_time.set_utc(seconds)
    notify_minute(state)
    {:reply, :ok, state}
  end

  @impl true
  def handle_info({:sandos_tick, unit_s, utc}, state) do
    unit = if unit_s == 1, do: :second, else: :minute
    local = to_local(utc, state.offset)
    for pid <- Map.keys(state.subs[unit]), do: send(pid, {:sandos_time, unit, local})
    {:noreply, state}
  end

  def handle_info({:DOWN, _ref, :process, pid, _}, state) do
    {:noreply, state |> drop(:second, pid) |> drop(:minute, pid)}
  end

  # After the clock or the time zone changed: what is on screen is stale.
  defp notify_minute(state) do
    local = to_local(div(:sandos_time.utc_ms(), 1000), state.offset)
    for pid <- Map.keys(state.subs.minute), do: send(pid, {:sandos_time, :minute, local})
  end

  defp drop(state, unit, pid) do
    subs = state.subs[unit]

    case Map.pop(subs, pid) do
      {nil, _} ->
        state

      {ref, rest} ->
        Process.demonitor(ref)
        if unit == :second and map_size(rest) == 0, do: :sandos_time.stop_ticks(@units.second)
        put_in_subs(state, unit, rest)
    end
  end

  defp put_in_subs(state, unit, subs) do
    SandOS.Keep.put({:time, unit}, Map.keys(subs))
    %{state | subs: Map.put(state.subs, unit, subs)}
  end

  defp kept(unit) do
    for pid <- SandOS.Keep.get({:time, unit}, []), into: %{}, do: {pid, Process.monitor(pid)}
  end
end
