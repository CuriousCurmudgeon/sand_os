defmodule Pos.Phone do
  @moduledoc """
  The phone link: Pebble protocol endpoints over PebbleOS's sessions
  (`:pos_pp`). Payloads are decoded and encoded by `Pos.Phone.Codec`.

  Handled so far: ping, time (get, set local, set UTC and time zone), the
  watch's versions, BlobDB's notification database (`Pos.Notify`) and
  Put Bytes for app packs (`Pos.Installer`). `connected?/0` says whether the phone's session is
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
    {:ok, %{connected: false, subs: [], transfer: Pos.Phone.PutBytes.new()}}
  end

  @impl true
  def handle_call(:connected?, _from, state), do: {:reply, state.connected, state}

  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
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
    msg = Codec.decode(endpoint, payload)

    if put_bytes?(msg) do
      {:noreply, put_bytes(msg, state)}
    else
      handle_message(msg)
      {:noreply, state}
    end
  end

  def handle_info({:DOWN, _, :process, pid, _}, state),
    do: {:noreply, %{state | subs: List.delete(state.subs, pid)}}

  def handle_info(_, state), do: {:noreply, state}

  # ---

  defp put_bytes?(msg) when is_tuple(msg),
    do: elem(msg, 0) in [:put_init, :put_data, :put_commit, :put_abort, :put_install]

  defp put_bytes?(_), do: false

  # Put Bytes: an app pack on its way. Installed once complete.
  defp put_bytes(msg, state) do
    case Pos.Phone.PutBytes.step(msg, state.transfer) do
      {response, transfer} ->
        reply(response)
        %{state | transfer: transfer}

      {response, transfer, {:install, name, pack}} ->
        case Pos.Installer.install(name, pack) do
          {:ok, module} ->
            IO.puts("pos: installed #{inspect(module)} (#{byte_size(pack)} bytes)")
            Pos.Apps.add(module)
            reply(response)

          {:error, reason} ->
            IO.puts("pos: cannot install #{name}: #{inspect(reason)}")
            {:put_response, _, cookie} = response
            reply({:put_response, :nack, cookie})
        end

        %{state | transfer: transfer}
    end
  end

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

  # BlobDB: the notification database is ours; the others not yet.
  @notifications 4

  defp handle_message({:blob_insert, token, @notifications, _key, value}) do
    case Codec.decode_timeline_item(value) do
      {:ok, item} ->
        Pos.Notify.insert(item)
        reply({:blob_response, token, :success})

      :error ->
        reply({:blob_response, token, :invalid_data})
    end
  end

  defp handle_message({:blob_delete, token, @notifications, key}) do
    Pos.Notify.delete(key)
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_clear, token, @notifications}) do
    Pos.Notify.clear()
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_insert, token, _db, _key, _value}),
    do: reply({:blob_response, token, :not_supported})

  defp handle_message({:blob_delete, token, _db, _}), do: reply({:blob_response, token, :not_supported})
  defp handle_message({:blob_clear, token, _db}), do: reply({:blob_response, token, :not_supported})
  defp handle_message({:blob_unknown, token, _db}), do: reply({:blob_response, token, :invalid_operation})

  # The phone app reboots the watch into the recovery firmware (PRF) to
  # install a firmware, so this is how a stock firmware gets back on.
  defp handle_message({:reset, :reset}), do: :pos_sys.reboot(:normal)
  defp handle_message({:reset, :prf}), do: :pos_sys.reboot(:recovery)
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

  # Phone apps choose protocols by the firmware's major version, so the
  # version is that of the PebbleOS we are built on, marked as ours.
  defp version_info do
    board = :pos_sys.board()
    {{major, minor, patch}, commit, timestamp} = :pos_sys.os_version()

    %{
      version: "v#{major}.#{minor}.#{patch}-pos",
      commit: commit,
      timestamp: timestamp,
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
