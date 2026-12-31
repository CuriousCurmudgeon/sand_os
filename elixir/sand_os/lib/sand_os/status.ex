defmodule SandOS.Status do
  @moduledoc """
  What the status bar shows (`SandOS.UI.StatusBar`): the time, the battery,
  whether the paired phone is there, and quiet time. Every open app is told to
  draw itself again when one of them changes.

  `get/0` only reads memory, so `render/1` may call it. This process asks
  others while it starts, and `SandOS.Time` and `SandOS.QuietTime`, which ask
  nobody back; the rest comes as messages.
  """
  use GenServer

  @empty %{time: nil, battery: nil, phone_away?: false, quiet?: false}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "What is known now; before the services run, nothing is."
  def get do
    SandOS.Keep.get(:status, @empty)
  rescue
    ArgumentError -> @empty
  end

  @doc "The caller gets `:sandos_redraw` when something changes."
  def subscribe(pid \\ self()), do: GenServer.cast(__MODULE__, {:subscribe, pid})

  @doc "Quiet time was changed by hand."
  def refresh, do: GenServer.cast(__MODULE__, :refresh)

  @impl true
  def init(_) do
    :ok = SandOS.Time.subscribe(:minute)
    :ok = SandOS.Power.subscribe()
    bluetooth = SandOS.Bluetooth.subscribe()

    status = %{
      time: nil,
      battery: SandOS.Power.battery(),
      phone_away?: away?(bluetooth),
      quiet?: false
    }

    {:ok, changed(%{status: nil, subs: SandOS.Keep.pids({:status, :subs})}, at(status, SandOS.Time.now()))}
  end

  @impl true
  def handle_cast({:subscribe, pid}, state) do
    Process.monitor(pid)
    {:noreply, put_subs(state, [pid | state.subs])}
  end

  def handle_cast(:refresh, state), do: {:noreply, changed(state, at(state.status, SandOS.Time.now()))}

  @impl true
  def handle_info({:sandos_time, :minute, now}, state), do: {:noreply, changed(state, at(state.status, now))}

  def handle_info({:sandos_power, :battery, battery}, state),
    do: {:noreply, changed(state, %{state.status | battery: battery})}

  def handle_info({:sandos_bluetooth, info}, state),
    do: {:noreply, changed(state, %{state.status | phone_away?: away?(info)})}

  def handle_info({:DOWN, _, :process, pid, _}, state), do: {:noreply, put_subs(state, List.delete(state.subs, pid))}
  def handle_info(_, state), do: {:noreply, state}

  @doc "The status at `now`: the time, without its seconds, and quiet time."
  def at(status, {_, {h, m, _}} = now),
    do: %{status | time: {h, m, 0}, quiet?: SandOS.QuietTime.on?(SandOS.QuietTime.get(), now)}

  # With no phone paired, none is missing.
  defp away?(info), do: info.paired and not info.connected

  defp changed(%{status: status} = state, status), do: state

  defp changed(state, status) do
    SandOS.Keep.put(:status, status)
    for pid <- state.subs, do: send(pid, :sandos_redraw)
    %{state | status: status}
  end

  defp put_subs(state, subs) do
    SandOS.Keep.put({:status, :subs}, subs)
    %{state | subs: subs}
  end
end
