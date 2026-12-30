defmodule SandOS.Power do
  @moduledoc """
  Backlight, vibration and battery.

    * `light_on/0` turns the backlight on and off again after a few
      seconds of quiet, like Pebble's: every call restarts the timer. In
      daylight it stays off. How bright and how long is in `SandOS.Settings`.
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

  # From this many lux on the screen can be read without, as in PebbleOS's own
  # firmware. An office has 300 to 500, a cloudy day 1000 and up.
  @daylight_lux 800
  # Without an answer from the sensor by then, the light goes on.
  @measure_ms 400
  @patterns %{short: [100], long: [500], double: [100, 100, 100]}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def light_on, do: GenServer.cast(__MODULE__, :light_on)
  def vibrate(pattern), do: GenServer.cast(__MODULE__, {:vibrate, pattern})
  def battery, do: GenServer.call(__MODULE__, :battery)
  @doc "Measures the light around again, even with the backlight on, which goes off for it."
  def measure_light, do: GenServer.cast(__MODULE__, :measure_light)
  @doc """
  The light around in lux when it was last measured, or nil. `:measuring`
  while it is: leave the backlight off then.
  """
  def lux, do: GenServer.call(__MODULE__, :lux)
  def subscribe, do: GenServer.call(__MODULE__, {:subscribe, self()})

  @impl true
  def init(_) do
    :ok = :sandos_power.subscribe()
    :ok = SandOS.Time.subscribe(:minute)
    # Left on by one that crashed.
    :sandos_power.backlight(0)
    :sandos_power.vibe(0)

    # light: :off, :measuring or :on; light_timer goes with it.
    {:ok,
     %{
       light: :off,
       light_timer: nil,
       lux: nil,
       vibe: {[], true},
       battery: sample(),
       subs: SandOS.Keep.pids({:power, :subs})
     }}
  end

  @impl true
  def handle_cast(:light_on, %{light: :on} = state), do: {:noreply, light(state)}
  def handle_cast(:light_on, %{light: :measuring} = state), do: {:noreply, state}

  def handle_cast(:light_on, state), do: {:noreply, measure(state)}

  def handle_cast(:measure_light, %{light: :measuring} = state), do: {:noreply, state}
  def handle_cast(:measure_light, state), do: {:noreply, measure(state)}

  def handle_cast({:vibrate, pattern}, state) do
    steps = if is_list(pattern), do: pattern, else: Map.get(@patterns, pattern, [])
    # A new pattern replaces the one playing.
    {:noreply, next_vibe_step(%{state | vibe: {steps, true}})}
  end

  @impl true
  def handle_call(:battery, _from, state), do: {:reply, state.battery, state}
  def handle_call(:lux, _from, %{light: :measuring} = state), do: {:reply, :measuring, state}
  def handle_call(:lux, _from, state), do: {:reply, state.lux, state}

  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, :ok, put_subs(state, [pid | state.subs])}
  end

  @impl true
  def handle_info(:light_off, state) do
    :sandos_power.backlight(0)
    {:noreply, %{state | light: :off, light_timer: nil}}
  end

  def handle_info({:sandos_power, {:light, lux}}, %{light: :measuring} = state) do
    state = %{state | lux: if(is_integer(lux), do: lux)}

    if daylight?(lux) do
      :erlang.cancel_timer(state.light_timer)
      # Off unless an app turned it on by itself.
      :sandos_power.backlight(0)
      {:noreply, %{state | light: :off, light_timer: nil}}
    else
      {:noreply, light(state)}
    end
  end

  def handle_info(:no_light, %{light: :measuring} = state), do: {:noreply, light(state)}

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

  @doc false
  def daylight?(lux), do: is_integer(lux) and lux > @daylight_lux

  defp measure(state) do
    if state.light_timer, do: :erlang.cancel_timer(state.light_timer)
    # It shines into the sensor. An app may have turned it on by itself.
    :sandos_power.backlight(0)

    case :sandos_power.light() do
      :ok -> %{state | light: :measuring, light_timer: :erlang.send_after(@measure_ms, self(), :no_light)}
      {:error, _} -> light(%{state | light_timer: nil})
    end
  end

  defp light(state) do
    if state.light_timer, do: :erlang.cancel_timer(state.light_timer)
    # Also when it is on: the brightness may have been changed.
    :sandos_power.backlight(SandOS.Settings.get(:brightness))
    %{state | light: :on, light_timer: :erlang.send_after(SandOS.Settings.get(:light_ms), self(), :light_off)}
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
