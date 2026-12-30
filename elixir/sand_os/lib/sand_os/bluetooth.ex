defmodule SandOS.Bluetooth do
  @moduledoc """
  Bluetooth: who may pair, and asking the user (`:sandos_bt`). What the phone
  says once connected goes to `SandOS.Phone`.

  The watch keeps one paired phone. With none, any phone can find it; with
  one, new phones are turned away unless the Bluetooth screen
  (`SandOS.Bluetooth.App`) is open, which calls `allow_pairing/0`. A new phone
  replaces the old one. Every pairing shows a code to compare with the
  phone's (`SandOS.Bluetooth.Pairing`), and only the user accepts it.

  The phone can read the watch's battery level. When it has been gone for
  25 seconds the watch vibrates; shorter losses go unnoticed, as on Pebble.

  `subscribe/0` gets `{:sandos_bluetooth, info}` with `t:info/0` on every
  change.
  """
  use GenServer

  @compile {:no_warn_undefined, :sandos_bt}

  @typedoc """
  * `:state` - `:starting`, `:up` or `:failed`
  * `:name` - what phones see, e.g. "Pebble 24F0"
  * `:address` - 6 bytes, least significant first
  * `:connected` - to the paired phone
  * `:paired` - whether there is a paired phone
  * `:pairing` - `nil`, `{:confirm, name | nil, code}`, `:waiting` (accepted
    here, not yet on the phone), `:paired` or `:not_paired`
  """
  @type info :: map()

  # As PebbleOS's own firmware.
  @gone_ms 25_000

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @spec info() :: info
  def info, do: GenServer.call(__MODULE__, :info)

  @doc "Changes from now on, to the caller. Returns the current `t:info/0`."
  def subscribe, do: GenServer.call(__MODULE__, {:subscribe, self()})

  @doc "Lets new phones pair for as long as the caller lives."
  def allow_pairing, do: GenServer.call(__MODULE__, {:allow_pairing, self()})

  @doc "Answers the pairing being asked about."
  def answer(accept) when is_boolean(accept), do: GenServer.cast(__MODULE__, {:answer, accept})

  @doc "Forgets the paired phone and drops its connection."
  def forget, do: GenServer.cast(__MODULE__, :forget)

  @doc "An address as people read it: `\"C0:00:00:00:00:01\"`."
  def format_address(address) do
    :erlang.binary_to_list(address)
    |> Enum.reverse()
    |> Enum.map(&hex/1)
    |> Enum.join(":")
  end

  defp hex(byte), do: <<hex_digit(div(byte, 16)), hex_digit(rem(byte, 16))>>
  defp hex_digit(n) when n < 10, do: ?0 + n
  defp hex_digit(n), do: ?A + n - 10

  @doc "Whether new phones may pair: with no phone yet, or while a screen allows it."
  def pairable?(paired, allowing), do: not paired or allowing != []

  @impl true
  def init(_) do
    :ok = :sandos_bt.subscribe()
    allowing = SandOS.Keep.pids({:bluetooth, :allowing})
    subs = SandOS.Keep.pids({:bluetooth, :subs})
    :ok = SandOS.Power.subscribe()
    state = %{conn: nil, allowing: allowing, subs: subs, pairing: nil, gone_timer: nil} |> read_info()
    tell_battery(SandOS.Power.battery())
    {:ok, update_pairable(state)}
  end

  @impl true
  def handle_call(:info, _from, state), do: {:reply, public(state), state}

  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, public(state), keep(%{state | subs: [pid | state.subs]})}
  end

  def handle_call({:allow_pairing, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, :ok, update_pairable(keep(%{state | allowing: [pid | state.allowing]}))}
  end

  @impl true
  def handle_cast({:answer, accept}, %{conn: conn} = state) when conn != nil do
    :sandos_bt.confirm(conn, accept)
    {:noreply, changed(%{state | conn: nil, pairing: if(accept, do: :waiting, else: :not_paired)})}
  end

  def handle_cast({:answer, _accept}, state), do: {:noreply, state}

  def handle_cast(:forget, state) do
    :sandos_bt.forget()
    {:noreply, state}
  end

  @impl true
  def handle_info({:sandos_bt, :state, bt_state}, state) do
    IO.puts("sandos: Bluetooth #{bt_state}")
    tell_battery(SandOS.Power.battery())
    {:noreply, state |> read_info() |> update_pairable() |> changed()}
  end

  def handle_info({:sandos_bt, :connected, connected}, state) do
    IO.puts("sandos: Bluetooth phone #{if connected, do: "connected", else: "gone"}")
    {:noreply, %{state | connected: connected} |> watch_gone() |> changed()}
  end

  def handle_info(:phone_gone, state) do
    # Not when the user forgot it.
    if state.paired and not state.connected do
      IO.puts("sandos: Bluetooth phone out of reach")
      unless SandOS.QuietTime.on?(), do: SandOS.Power.vibrate(:long)
    end

    {:noreply, %{state | gone_timer: nil}}
  end

  def handle_info({:sandos_power, :battery, battery}, state) do
    tell_battery(battery)
    {:noreply, state}
  end

  def handle_info({:sandos_bt, :bonds, count}, state) do
    IO.puts("sandos: Bluetooth phones paired: #{count}")
    {:noreply, %{state | paired: count > 0} |> update_pairable() |> changed()}
  end

  def handle_info({:sandos_bt, :pair_request, {conn, name, code}}, state) do
    name = if name == :undefined, do: nil, else: name
    IO.puts("sandos: Bluetooth pairing with #{name || "a phone"}, code #{code}")
    state = changed(%{state | conn: conn, pairing: {:confirm, name, code}})
    SandOS.Power.vibrate(:double)
    SandOS.Power.light_on()
    SandOS.Apps.open_async(SandOS.Bluetooth.Pairing)
    {:noreply, state}
  end

  # Also when the phone went away, or nobody answered.
  def handle_info({:sandos_bt, :pair_done, success}, state) do
    IO.puts("sandos: Bluetooth #{if success, do: "paired", else: "not paired"}")
    pairing = if success, do: :paired, else: :not_paired
    {:noreply, changed(%{state | conn: nil, pairing: pairing})}
  end

  def handle_info({:DOWN, _, :process, pid, _}, state) do
    state = keep(%{state | subs: List.delete(state.subs, pid)})

    if pid in state.allowing do
      allowing = Enum.reject(state.allowing, fn p -> p == pid end)
      {:noreply, update_pairable(keep(%{state | allowing: allowing}))}
    else
      {:noreply, state}
    end
  end

  def handle_info(_, state), do: {:noreply, state}

  defp watch_gone(state) do
    if state.gone_timer, do: :erlang.cancel_timer(state.gone_timer)
    timer = if state.connected, do: nil, else: :erlang.send_after(@gone_ms, self(), :phone_gone)
    %{state | gone_timer: timer}
  end

  defp tell_battery(%{percent: percent}) when is_integer(percent), do: :sandos_bt.battery(percent)
  defp tell_battery(_), do: :ok

  defp read_info(state) do
    {bt_state, name, address, connected, bonds} = :sandos_bt.info()

    Map.merge(state, %{
      state: bt_state,
      name: name,
      address: address,
      connected: connected,
      paired: bonds > 0
    })
  end

  defp keep(state) do
    SandOS.Keep.put({:bluetooth, :allowing}, state.allowing)
    SandOS.Keep.put({:bluetooth, :subs}, state.subs)
    state
  end

  defp update_pairable(state) do
    if state.state == :up, do: :sandos_bt.set_pairable(pairable?(state.paired, state.allowing))
    state
  end

  defp changed(state) do
    info = public(state)
    for pid <- state.subs, do: send(pid, {:sandos_bluetooth, info})
    state
  end

  defp public(state), do: Map.take(state, [:state, :name, :address, :connected, :paired, :pairing])
end
