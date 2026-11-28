defmodule Pos.Phone do
  @moduledoc """
  The phone link: Pebble protocol endpoints over PebbleOS's sessions
  (`:pos_pp`). Payloads are decoded and encoded by `Pos.Phone.Codec`.

  Handled so far: ping, time (get, set local, set UTC and time zone), the
  watch's versions. `connected?/0` says whether the phone's session is
  open; `subscribe/0` gets `{:pos_phone, :connected | :disconnected}`.
  """
  use GenServer

  alias Pos.Phone.Codec

  @compile {:no_warn_undefined, [:pos_pp, :pos_sys]}

  # Capabilities this firmware implements, reported in the version
  # response. They grow with the endpoints.
  @capabilities []

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def connected?, do: GenServer.call(__MODULE__, :connected?)
  def subscribe, do: GenServer.call(__MODULE__, {:subscribe, self()})

  @impl true
  def init(_) do
    :ok = :pos_pp.subscribe()
    {:ok, %{connected: false, subs: []}}
  end

  @impl true
  def handle_call(:connected?, _from, state), do: {:reply, state.connected, state}

  def handle_call({:subscribe, pid}, _from, state) do
    :erlang.monitor(:process, pid)
    {:reply, :ok, %{state | subs: [pid | state.subs]}}
  end

  @impl true
  def handle_info({:pos_pp, :session, event}, state) do
    connected = event == :opened
    IO.puts("pos: phone #{if connected, do: "connected", else: "disconnected"}")
    note = if connected, do: :connected, else: :disconnected
    for pid <- state.subs, do: send(pid, {:pos_phone, note})
    {:noreply, %{state | connected: connected}}
  end

  def handle_info({:pos_pp, endpoint, payload}, state) do
    endpoint |> Codec.decode(payload) |> handle_message()
    {:noreply, state}
  end

  def handle_info({:DOWN, _, :process, pid, _}, state),
    do: {:noreply, %{state | subs: :lists.delete(pid, state.subs)}}

  def handle_info(_, state), do: {:noreply, state}

  # ---

  defp handle_message({:ping, cookie}), do: reply({:pong, cookie})

  defp handle_message(:get_time) do
    {date, time} = Pos.Time.now()
    local = :calendar.datetime_to_gregorian_seconds({date, time}) - 62_167_219_200
    reply({:time, local})
  end

  defp handle_message({:set_utc, utc, offset, tz}) do
    Pos.Time.set_utc(utc)
    Pos.Time.set_utc_offset(offset)
    IO.puts("pos: time set by the phone, UTC offset #{offset} s (#{tz})")
  end

  defp handle_message({:set_localtime, local}) do
    Pos.Time.set_utc(local - Pos.Time.utc_offset())
  end

  defp handle_message(:version_request), do: reply({:version_response, version_info()})

  defp handle_message({:reset, kind}), do: IO.puts("pos: phone asked for #{inspect(kind)}, ignored")
  defp handle_message({:system_message, type}), do: IO.puts("pos: system message #{type}")

  defp handle_message({:unknown, endpoint, payload}),
    do: IO.puts("pos: unhandled message on endpoint #{endpoint}, #{byte_size(payload)} bytes")

  defp reply(msg) do
    {endpoint, payload} = Codec.encode(msg)

    case :pos_pp.send(endpoint, payload) do
      :ok -> :ok
      {:error, errno} -> IO.puts("pos: cannot send to the phone (#{errno})")
    end
  end

  defp version_info do
    board = :pos_sys.board()

    %{
      version: "v0.1.0-pos",
      commit: "",
      timestamp: 0,
      hw_platform: hw_platform(board),
      board: board,
      serial: "POS000000001",
      bt_address: <<0, 0, 0, 0, 0, 0>>,
      language: "en_US",
      capabilities: @capabilities
    }
  end

  # PebbleOS's FirmwareMetadataPlatform numbers.
  defp hw_platform("qemu_emery"), do: 0xF5
  defp hw_platform("obelix@dvt"), do: 17
  defp hw_platform("obelix@pvt"), do: 18
  defp hw_platform(_), do: 0
end
