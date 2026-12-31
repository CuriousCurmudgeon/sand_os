defmodule SandOS.Phone do
  @moduledoc """
  The phone link: Pebble protocol endpoints over PebbleOS's sessions
  (`:sandos_pp`). Payloads are decoded and encoded by `SandOS.Phone.Codec`.

  Handled so far: ping, time (get, set local, set UTC and time zone), the
  watch's versions and colour, which app runs, BlobDB's databases of
  notifications (`SandOS.Notify`), pins and reminders (`SandOS.Timeline`),
  the weather (`SandOS.Weather`), what the user chose for each app
  (`SandOS.Notify.Prefs`), screenshots (`SandOS.Phone.Screenshot`) and
  Put Bytes for app packs (`SandOS.Installer`) and firmware
  (`SandOS.Phone.Update`). `connected?/0` says whether the phone's session is
  open; `subscribe/0` gets `{:sandos_phone, :connected | :disconnected}`.

  AppMessage (`SandOS.Phone.AppMessage`): an app calls `app_subscribe/1` with
  its UUID and then gets `{:sandos_app_message, Dict}` for each message its
  phone side sends, acked here. `app_send/2` sends one, and `app_started/1`
  tells the phone the app is running, as PebbleOS's app run state does.
  """
  use GenServer

  alias SandOS.Phone.AppMessage
  alias SandOS.Phone.Codec
  alias SandOS.Phone.Update

  # App run state: tells the phone which app runs, for PebbleKit JS.
  @app_run_state 0x0034

  # What we say runs when no app with a UUID does: any watchface of ours. The
  # phone app does not finish connecting until it is told something. Made up;
  # phone apps ignore those they do not know.
  @watchface_uuid SandOS.Phone.AppMessage.uuid("5a4d05fa-ce00-4c0c-9d6e-73616e646f73")

  @compile {:no_warn_undefined, [:sandos_bt, :sandos_pp, :sandos_sys]}

  # Capabilities this firmware implements, reported in the version
  # response. They grow with the endpoints.
  # The phone app sends the weather only to a watch with the weather app.
  @capabilities [:weather_app]

  # The phone says nothing for this long: the update is over. Stock's times.
  @update_timeout_ms 40_000
  # For the screen to show that it is done.
  @restart_after_ms 2000
  # A firmware's chunks are garbage of 2 KB each, which the VM does not count.
  @collect_every 8

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def connected?, do: GenServer.call(__MODULE__, :connected?)
  def subscribe, do: GenServer.call(__MODULE__, {:subscribe, self()})

  def app_subscribe(uuid), do: GenServer.call(__MODULE__, {:app_subscribe, uuid, self()})
  def app_send(uuid, dict), do: GenServer.cast(__MODULE__, {:app_send, uuid, dict})
  @doc "An iPhone's app sent a notification. The Pebble app lists it then, for the user to choose."
  def app_seen(app_id, name), do: GenServer.cast(__MODULE__, {:app_seen, app_id, name})
  def app_started(uuid), do: GenServer.cast(__MODULE__, {:app_started, uuid})

  @doc """
  How far the update is, in percent, or `:restarting` or `:failed`; then the
  caller gets `{:sandos_update, status}` on each change.
  """
  def update_subscribe, do: GenServer.call(__MODULE__, {:update_subscribe, self()})

  @impl true
  def init(_) do
    # Tells us if a session is open.
    :ok = :sandos_pp.subscribe()
    {apps, running} = SandOS.Keep.get({:phone, :apps}, {%{}, nil})
    for {_uuid, pid} <- apps, do: Process.monitor(pid)

    {:ok,
     %{
       connected: false,
       subs: SandOS.Keep.pids({:phone, :subs}),
       transfer: SandOS.Phone.PutBytes.new(),
       apps: apps,
       txid: 0,
       running: running,
       # Of an iPhone's, told of on this connection.
       seen: [],
       screenshot: nil,
       # A firmware on its way: SandOS.Phone.Update's.
       update: nil,
       update_timer: nil,
       update_screen: nil,
       chunks: 0
     }}
  end

  @impl true
  def handle_call(:connected?, _from, state), do: {:reply, state.connected, state}

  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, :ok, keep(%{state | subs: [pid | state.subs]})}
  end

  def handle_call({:app_subscribe, uuid, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, :ok, keep(%{state | apps: Map.put(state.apps, uuid, pid)})}
  end

  def handle_call({:update_subscribe, pid}, _from, state),
    do: {:reply, update_status(state.update), %{state | update_screen: pid}}

  @impl true
  def handle_cast({:app_send, uuid, dict}, state) do
    txid = rem(state.txid + 1, 256)
    send_raw(AppMessage.endpoint(), AppMessage.encode_push(txid, uuid, dict))
    {:noreply, %{state | txid: txid}}
  end

  def handle_cast({:app_seen, app_id, name}, state) do
    if state.connected and app_id not in state.seen and byte_size(app_id) < 256 do
      reply({:app_seen, length(state.seen) + 1, app_id, name})
      {:noreply, %{state | seen: [app_id | state.seen]}}
    else
      {:noreply, state}
    end
  end

  # The phone learns which app runs from this, now and when it asks.
  def handle_cast({:app_started, uuid}, state) do
    send_raw(@app_run_state, <<0x01, uuid::binary-size(16)>>)
    {:noreply, keep(%{state | running: uuid})}
  end

  @impl true
  def handle_info({:sandos_pp, @app_run_state, <<0x03, _::binary>>}, state) do
    running = state.running || @watchface_uuid
    send_raw(@app_run_state, <<0x01, running::binary-size(16)>>)
    {:noreply, state}
  end

  def handle_info({:sandos_pp, @app_run_state, _}, state), do: {:noreply, state}

  def handle_info({:sandos_pp, 0x0030, payload}, state) do
    case AppMessage.decode(payload) do
      {:push, txid, uuid, dict} ->
        case Map.fetch(state.apps, uuid) do
          {:ok, pid} ->
            send_raw(AppMessage.endpoint(), AppMessage.encode_ack(txid))
            send(pid, {:sandos_app_message, dict})

          :error ->
            send_raw(AppMessage.endpoint(), AppMessage.encode_nack(txid))
        end

      {:invalid, txid} ->
        send_raw(AppMessage.endpoint(), AppMessage.encode_nack(txid))

      {:nack, txid} ->
        IO.puts("sandos: the phone turned down app message #{txid}")

      _ ->
        :ok
    end

    {:noreply, state}
  end

  def handle_info({:sandos_pp, :session, event}, state) do
    connected = event == :opened
    IO.puts("sandos: phone #{if connected, do: "connected", else: "disconnected"}")
    note = if connected, do: :connected, else: :disconnected
    for pid <- state.subs, do: send(pid, {:sandos_phone, note})
    state = %{state | connected: connected, seen: []}
    {:noreply, if(connected, do: state, else: stop_update(state, :disconnected))}
  end

  def handle_info({:sandos_pp, endpoint, payload}, state) do
    msg = Codec.decode(endpoint, payload)

    cond do
      update?(msg, state) ->
        {:noreply, update(msg, state)}

      put_bytes?(msg) ->
        {:noreply, put_bytes(msg, state)}

      msg == :screenshot_request ->
        {:noreply, screenshot(state)}

      true ->
        handle_message(msg)
        {:noreply, state}
    end
  end

  def handle_info({:sandos_fw, _} = msg, %{update: update} = state) when update != nil,
    do: {:noreply, step_update(msg, state)}

  def handle_info({:update_timeout, timer}, %{update_timer: {timer, _}} = state),
    do: {:noreply, stop_update(state, :timeout)}

  def handle_info(:update_restart, _), do: :sandos_sys.reboot(:normal)

  def handle_info({:DOWN, _, :process, pid, _}, %{screenshot: pid} = state),
    do: {:noreply, %{state | screenshot: nil}}

  def handle_info({:DOWN, _, :process, pid, _}, state) do
    apps = for {uuid, p} <- state.apps, p != pid, into: %{}, do: {uuid, p}
    running = if Map.get(state.apps, state.running) == pid, do: nil, else: state.running
    {:noreply, keep(%{state | subs: List.delete(state.subs, pid), apps: apps, running: running})}
  end

  def handle_info(_, state), do: {:noreply, state}

  # ---

  defp keep(state) do
    SandOS.Keep.put({:phone, :subs}, state.subs)
    SandOS.Keep.put({:phone, :apps}, {state.apps, state.running})
    state
  end

  defp screenshot(%{screenshot: nil} = state) do
    {pid, _} = SandOS.Phone.Screenshot.start()
    %{state | screenshot: pid}
  end

  defp screenshot(state) do
    reply({:screenshot_error, :busy})
    state
  end

  defp update?({:update_start, _, _}, _), do: true
  defp update?(:update_status_request, _), do: false
  defp update?(msg, state) when msg in [:update_complete, :update_failed], do: state.update != nil
  defp update?(msg, state), do: put_bytes?(msg) and Update.takes?(msg, state.update)

  defp update({:update_start, done, left}, state) do
    state = stop_update(state, :started_over)

    if SandOS.Keep.get(:low_power, false) do
      reply({:update_started, :cancelled})
      state
    else
      IO.puts("sandos: update from the phone, #{left} bytes")
      :sandos_pp.fast(600)
      SandOS.Power.light_on()
      state = watch_update(%{state | update: Update.new(done + left), update_screen: nil})
      SandOS.Apps.open_async(SandOS.Phone.UpdateScreen)
      reply({:update_started, :started})
      state
    end
  end

  # A firmware, but the phone did not say that an update starts.
  defp update({:put_init, _, _, _}, %{update: nil} = state) do
    reply({:put_response, :nack, 0})
    state
  end

  defp update(msg, state), do: step_update(msg, state)

  defp step_update(msg, %{update: before} = state) do
    {response, update} = Update.step(msg, before)
    if response, do: reply(response)
    state = after_update(%{state | update: update}, update_status(before))
    if rem(state.chunks, @collect_every) == 0, do: :erlang.garbage_collect()
    %{state | chunks: state.chunks + 1}
  end

  defp stop_update(%{update: %{status: :receiving}} = state, reason) do
    {_, update} = Update.stop(state.update, reason)
    after_update(%{state | update: update}, nil)
  end

  defp stop_update(state, _), do: state

  defp after_update(state, before) do
    status = update_status(state.update)
    if status != before and state.update_screen, do: send(state.update_screen, {:sandos_update, status})

    case status do
      :failed ->
        :sandos_pp.fast(0)
        # A screen that is still opening asks, and hears the same.
        %{unwatch_update(state) | update: nil, update_screen: nil}

      :restarting ->
        if before != :restarting do
          IO.puts("sandos: update complete")
          :erlang.send_after(@restart_after_ms, self(), :update_restart)
        end

        unwatch_update(state)

      _ ->
        watch_update(state)
    end
  end

  # Without an update there is nothing to wait for.
  defp update_status(nil), do: :failed
  defp update_status(%{status: :receiving} = update), do: Update.percent(update)
  defp update_status(%{status: status}), do: status

  defp watch_update(state) do
    state = unwatch_update(state)
    id = make_ref()
    %{state | update_timer: {id, :erlang.send_after(@update_timeout_ms, self(), {:update_timeout, id})}}
  end

  defp unwatch_update(%{update_timer: nil} = state), do: state

  defp unwatch_update(%{update_timer: {_, timer}} = state) do
    :erlang.cancel_timer(timer)
    %{state | update_timer: nil}
  end

  defp put_bytes?(msg) when is_tuple(msg),
    do: elem(msg, 0) in [:put_init, :put_data, :put_commit, :put_abort, :put_install]

  defp put_bytes?(_), do: false

  # Put Bytes: an app pack on its way. Installed once complete.
  defp put_bytes(msg, state) do
    case SandOS.Phone.PutBytes.step(msg, state.transfer) do
      {response, transfer} ->
        reply(response)
        %{state | transfer: transfer}

      {response, transfer, {:install, name, pack}} ->
        case SandOS.Installer.install(name, pack) do
          {:ok, module} ->
            IO.puts("sandos: installed #{inspect(module)} (#{byte_size(pack)} bytes)")
            SandOS.Apps.add(module)
            reply(response)

          {:error, reason} ->
            IO.puts("sandos: cannot install #{name}: #{inspect(reason)}")
            {:put_response, _, cookie} = response
            reply({:put_response, :nack, cookie})
        end

        %{state | transfer: transfer}
    end
  end

  defp handle_message({:ping, cookie}), do: reply({:pong, cookie})

  defp handle_message(:get_time) do
    {date, time} = SandOS.Time.now()
    local = :calendar.datetime_to_gregorian_seconds({date, time}) - 62_167_219_200
    reply({:time, local})
  end

  defp handle_message({:set_utc, utc, offset, tz}) do
    SandOS.Time.set_utc(utc)
    SandOS.Time.set_utc_offset(offset)
    IO.puts("sandos: time set by the phone, UTC offset #{offset} s (#{tz})")
  end

  defp handle_message({:set_localtime, local}) do
    SandOS.Time.set_utc(local - SandOS.Time.utc_offset())
  end

  defp handle_message(:version_request), do: reply({:version_response, version_info()})
  defp handle_message(:color_request), do: reply({:color, :sandos_sys.color()})
  defp handle_message(:registry_request), do: reply(:registry_error)

  # BlobDB: databases of pins, reminders, notifications, the weather and apps' settings; the others not yet.
  @timeline %{1 => :pin, 3 => :reminder}
  @notifications 4
  @weather 5
  @app_prefs 6

  defp handle_message({:blob_insert, token, db, _key, value}) when is_map_key(@timeline, db) do
    status =
      with {:ok, decoded} <- Codec.decode_timeline_item(value),
           {:ok, item} <- SandOS.Timeline.item(decoded),
           :ok <- SandOS.Timeline.insert(item) do
        :success
      else
        {:error, :full} -> :database_full
        _ -> :invalid_data
      end

    reply({:blob_response, token, status})
  end

  defp handle_message({:blob_delete, token, db, key}) when is_map_key(@timeline, db) do
    SandOS.Timeline.delete(@timeline[db], key)
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_clear, token, db}) when is_map_key(@timeline, db) do
    SandOS.Timeline.clear(@timeline[db])
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_insert, token, @notifications, _key, value}) do
    case Codec.decode_timeline_item(value) do
      {:ok, item} ->
        SandOS.Notify.insert(item)
        reply({:blob_response, token, :success})

      :error ->
        reply({:blob_response, token, :invalid_data})
    end
  end

  defp handle_message({:blob_delete, token, @notifications, key}) do
    SandOS.Notify.delete(key)
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_clear, token, @notifications}) do
    SandOS.Notify.clear()
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_insert, token, @weather, key, value}) do
    status =
      case SandOS.Weather.insert(key, value) do
        :ok -> :success
        {:error, :full} -> :database_full
        _ -> :invalid_data
      end

    IO.puts("sandos: weather from the phone: #{status}")
    reply({:blob_response, token, status})
  end

  defp handle_message({:blob_delete, token, @weather, key}) do
    SandOS.Weather.delete(key)
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_clear, token, @weather}) do
    SandOS.Weather.clear()
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_insert, token, @app_prefs, app_id, value}) do
    status =
      with {:ok, attributes} <- Codec.decode_app_prefs(value),
           :ok <- SandOS.Notify.Prefs.insert(app_id, attributes) do
        :success
      else
        {:error, :full} -> :database_full
        _ -> :invalid_data
      end

    reply({:blob_response, token, status})
  end

  defp handle_message({:blob_delete, token, @app_prefs, app_id}) do
    SandOS.Notify.Prefs.delete(app_id)
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_clear, token, @app_prefs}) do
    SandOS.Notify.Prefs.clear()
    reply({:blob_response, token, :success})
  end

  defp handle_message({:blob_written, _token, 1}), do: :ok
  defp handle_message({:blob_written, _token, status}), do: IO.puts("sandos: the phone did not take an app (#{status})")

  defp handle_message({:blob_insert, token, _db, _key, _value}),
    do: reply({:blob_response, token, :not_supported})

  defp handle_message({:blob_delete, token, _db, _}), do: reply({:blob_response, token, :not_supported})
  defp handle_message({:blob_clear, token, _db}), do: reply({:blob_response, token, :not_supported})
  defp handle_message({:blob_unknown, token, _db}), do: reply({:blob_response, token, :invalid_operation})

  # The phone app reboots the watch into the recovery firmware (PRF) to
  # install a firmware, so this is how a stock firmware gets back on.
  defp handle_message({:reset, :reset}), do: :sandos_sys.reboot(:normal)
  defp handle_message({:reset, :prf}), do: :sandos_sys.reboot(:recovery)
  defp handle_message({:reset, kind}), do: IO.puts("sandos: phone asked for #{inspect(kind)}, ignored")
  defp handle_message(:update_status_request), do: reply(:update_status)
  defp handle_message({:system_message, type}), do: IO.puts("sandos: system message #{type}")

  defp handle_message({:unknown, endpoint, payload}),
    do: IO.puts("sandos: unhandled message on endpoint #{endpoint}, #{byte_size(payload)} bytes")

  defp reply(msg) do
    {endpoint, payload} = Codec.encode(msg)
    send_raw(endpoint, payload)
  end

  defp send_raw(endpoint, payload) do
    case :sandos_pp.send(endpoint, payload) do
      :ok -> :ok
      {:error, errno} -> IO.puts("sandos: cannot send to the phone (#{errno})")
    end
  end

  # Phone apps choose protocols by the firmware's major version, so the
  # version is that of the PebbleOS we are built on, marked as ours.
  defp version_info do
    {{major, minor, patch}, commit, timestamp} = :sandos_sys.os_version()
    {_state, _name, bt_address, _connected, _bonds} = :sandos_bt.info()

    %{
      version: "v#{major}.#{minor}.#{patch}-sandos",
      commit: commit,
      timestamp: timestamp,
      slot: :sandos_sys.firmware_slot(),
      recovery: :sandos_sys.recovery_version(),
      hw_platform: :sandos_sys.hw_platform(),
      board: :sandos_sys.board(),
      serial: :sandos_sys.serial(),
      bt_address: bt_address,
      language: "en_US",
      capabilities: @capabilities
    }
  end
end
