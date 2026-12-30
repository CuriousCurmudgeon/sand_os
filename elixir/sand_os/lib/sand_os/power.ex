defmodule SandOS.Power do
  @moduledoc """
  Backlight, vibration and battery.

    * `light_on/0` turns the backlight on and off again after a few
      seconds of quiet, like Pebble's: every call restarts the timer.
      How bright and how long is in `SandOS.Settings`.
    * `vibrate/1` plays a pattern: `:short`, `:long`, `:double`, or a list
      of alternating on/off durations in ms, starting with on, as strong
      as set in `SandOS.Settings`.
    * `battery/0` is the last battery sample, refreshed every minute and
      when power is plugged or unplugged. `subscribe/0` gets
      `{:sandos_power, :battery, battery}` on every change of percent or
      charging state.
  """
  use GenServer

  @compile {:no_warn_undefined, :sandos_power}

  @patterns %{short: [100], long: [500], double: [100, 100, 100]}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def light_on, do: GenServer.cast(__MODULE__, :light_on)
  def vibrate(pattern), do: GenServer.cast(__MODULE__, {:vibrate, pattern})
  def battery, do: GenServer.call(__MODULE__, :battery)
  def subscribe, do: GenServer.call(__MODULE__, {:subscribe, self()})

  @impl true
  def init(_) do
    :ok = :sandos_power.subscribe()
    :ok = SandOS.Time.subscribe(:minute)
    # Left on by one that crashed.
    :sandos_power.backlight(0)
    :sandos_power.vibe(0)
    {:ok, %{light_timer: nil, vibe: {[], true}, battery: sample(), subs: SandOS.Keep.pids({:power, :subs})}}
  end

  @impl true
  def handle_cast(:light_on, state) do
    if state.light_timer, do: :erlang.cancel_timer(state.light_timer)
    # Also when it is on: the brightness may have been changed.
    :sandos_power.backlight(SandOS.Settings.get(:brightness))
    timer = :erlang.send_after(SandOS.Settings.get(:light_ms), self(), :light_off)
    {:noreply, %{state | light_timer: timer}}
  end

  def handle_cast({:vibrate, pattern}, state) do
    steps = if is_list(pattern), do: pattern, else: Map.get(@patterns, pattern, [])
    # A new pattern replaces the one playing.
    {:noreply, next_vibe_step(%{state | vibe: {steps, true}})}
  end

  @impl true
  def handle_call(:battery, _from, state), do: {:reply, state.battery, state}

  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, :ok, put_subs(state, [pid | state.subs])}
  end

  @impl true
  def handle_info(:light_off, state) do
    :sandos_power.backlight(0)
    {:noreply, %{state | light_timer: nil}}
  end

  def handle_info(:vibe_step, state), do: {:noreply, next_vibe_step(state)}

  def handle_info({:sandos_time, :minute, _}, state), do: {:noreply, refresh(state)}
  def handle_info({:sandos_power, {:charger, _}}, state), do: {:noreply, refresh(state)}

  def handle_info({:DOWN, _, :process, pid, _}, state),
    do: {:noreply, put_subs(state, List.delete(state.subs, pid))}

  def handle_info(_, state), do: {:noreply, state}

  defp put_subs(state, subs) do
    SandOS.Keep.put({:power, :subs}, subs)
    %{state | subs: subs}
  end

  # state.vibe is {durations left, whether the next one is on}.
  defp next_vibe_step(%{vibe: {[], _}} = state) do
    :sandos_power.vibe(0)
    %{state | vibe: {[], true}}
  end

  defp next_vibe_step(%{vibe: {[ms | rest], on?}} = state) do
    :sandos_power.vibe(if on?, do: SandOS.Settings.get(:vibration), else: 0)
    :erlang.send_after(ms, self(), :vibe_step)
    %{state | vibe: {rest, not on?}}
  end

  defp refresh(state) do
    battery = sample()

    if Map.get(battery, :percent) != Map.get(state.battery, :percent) or
         Map.get(battery, :charging) != Map.get(state.battery, :charging) do
      for pid <- state.subs, do: send(pid, {:sandos_power, :battery, battery})
    end

    %{state | battery: battery}
  end

  # The fuel gauge's, or without one a guess from the voltage.
  defp percent(charge, _mv) when is_integer(charge), do: charge
  defp percent(_, mv), do: SandOS.Power.Battery.percent(mv)

  defp sample do
    case :sandos_power.battery() do
      {mv, ua, mc, status, plugged} ->
        %{
          percent: percent(:sandos_power.charge(), mv),
          millivolts: mv,
          current_ua: ua,
          temp_c: div(mc, 1000),
          charging: status in [:trickle, :constant_current, :constant_voltage],
          plugged: plugged
        }

      {:error, _} ->
        %{percent: nil, charging: false, plugged: false}
    end
  end
end
