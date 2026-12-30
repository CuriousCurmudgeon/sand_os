defmodule SandOS.Power.Low do
  @moduledoc """
  Looks after a battery that runs low: warns at 10 and at 5 percent, and at 4
  percent leaves only the time (`SandOS.Power.LowFace`), with touch and shake
  off, until the watch is on its charger. 4 percent is stock's limit on the
  Pebble Time 2.
  """
  use GenServer

  @compile {:no_warn_undefined, [:sandos_input, :sandos_accel]}

  @warnings [10, 5]
  @low 4

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @impl true
  def init(_) do
    :ok = SandOS.Power.subscribe()
    {:ok, step(SandOS.Power.battery(), new())}
  end

  @impl true
  def handle_info({:sandos_power, :battery, battery}, state), do: {:noreply, step(battery, state)}
  def handle_info(_, state), do: {:noreply, state}

  defp step(battery, state) do
    {action, state} = next(battery, state)
    act(action)
    state
  end

  defp act(:warn) do
    SandOS.Power.vibrate(:short)
    SandOS.Power.light_on()
    SandOS.Apps.open_async(SandOS.Power.Warning)
  end

  defp act({:low, low?}) do
    IO.puts("sandos: low power #{if low?, do: "on", else: "off"}")
    if low?, do: SandOS.Power.vibrate(:short)
    SandOS.Apps.set_low_power_async(low?)
    :sandos_input.touch(not low?)
    :sandos_accel.shake(not low?)
  end

  defp act(nil), do: :ok

  @doc false
  # warned: the lowest percentage warned of since it was last charged.
  def new, do: %{warned: 100, low: false}

  @doc "What to do about a battery: `:warn`, `{:low, on?}` or nil, and the new state."
  def next(%{percent: nil}, state), do: {nil, state}

  def next(%{percent: percent} = battery, state) do
    cond do
      battery.charging or battery.plugged -> {if(state.low, do: {:low, false}), new()}
      # The gauge may go up a percent again: only a charger ends it.
      state.low -> {nil, state}
      percent <= @low -> {{:low, true}, %{state | low: true}}
      warning = due(percent, state.warned) -> {:warn, %{state | warned: warning}}
      true -> {nil, state}
    end
  end

  # The lowest one reached, if not warned of yet.
  defp due(percent, warned) do
    case for(w <- @warnings, percent <= w, w < warned, do: w) do
      [] -> nil
      reached -> Enum.min(reached)
    end
  end
end
