defmodule SandOS.Ancs do
  @moduledoc """
  The notifications of an iPhone, for `SandOS.Notify`. iOS gives them to a
  paired watch itself, without the Pebble app, through the Apple Notification
  Center Service (`:sandos_ancs`).

  The phone tells that a notification came, changed or went, by a number (the
  uid) that is good for one connection. What it says must be asked for, and so
  must the name of its app, one request at a time: the rest wait in a queue.

  On connecting, iOS tells of everything in its notification center again.
  Those are for the phone to show, except the ones that came while the watch
  was away: see `verdict/4`.

  iOS sends the notifications of all apps: those the user muted in the Pebble
  app are left out here (`SandOS.Notify.Prefs`).

  An iPhone may stop sending although it stays connected. So every 15 minutes
  the watch asks for a notification that does not exist, to see whether it is
  answered. If not, or after 6 hours without news, it asks anew to be sent
  them. Both as in PebbleOS's own firmware.
  """
  use GenServer

  alias SandOS.Ancs.Codec
  alias SandOS.Notify.{Log, Prefs}

  @compile {:no_warn_undefined, :sandos_ancs}

  @max_queue 16
  @max_names 30
  @timeout_ms 10_000

  # The notification asked about is gone. ATT error of the service.
  @invalid_parameter 0xA2

  # In minutes, and the number of a notification that never exists.
  @check_every 15
  @silent_for 6 * 60
  @no_uid <<0xFFFFFFFF::32>>

  # The clocks of phone and watch differ a little.
  @slack_s 60
  # What came longer ago is listed, without vibrating.
  @alert_max_age_s 5 * 60

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc """
  Has the phone do what it offers for a notification (its `:id` in
  `SandOS.Notify`): `:positive`, such as answering a call, or `:negative`, such
  as declining it, or clearing a message.
  """
  def perform({:ancs, session, uid}, action) when action in [:positive, :negative],
    do: GenServer.cast(__MODULE__, {:perform, session, uid, action})

  @doc """
  What to do with a notification, posted at `date`: `:alert`, `:quiet` (list
  it) or `:known` (it is news only to a watch that has it already, under the
  uid of an earlier connection). `lost` is when the last connection ended,
  `nil` if there was none; after a restart it is what `lost_before/1` says. All
  in seconds.
  """
  def verdict(%{event: :modified}, _date, _lost, _now), do: :known
  def verdict(%{pre_existing: false, silent: silent}, _, _, _), do: if(silent, do: :quiet, else: :alert)
  def verdict(_event, date, lost, _now) when date == nil or lost == nil, do: :known
  def verdict(_event, date, lost, _now) when date < lost - @slack_s, do: :known

  def verdict(%{silent: silent}, date, _lost, now),
    do: if(silent or now - date > @alert_max_age_s, do: :quiet, else: :alert)

  @doc """
  When the last connection ended, as far as is known after a restart: right
  after the newest notification it brought. That one is not news, a later one is.
  """
  def lost_before(nil), do: nil
  def lost_before(newest), do: newest + @slack_s + 1

  @doc "Adds an event to the queue. Full, it loses the oldest; one that waits already stays."
  def enqueue(queue, event) do
    if Enum.any?(queue, fn e -> e.uid == event.uid end) do
      queue
    else
      queue = queue ++ [event]
      if length(queue) > @max_queue, do: tl(queue), else: queue
    end
  end

  @impl true
  def init(_) do
    :ok = :sandos_ancs.subscribe()
    :ok = SandOS.Time.subscribe(:minute)
    Log.add("started")

    {:ok,
     %{
       # Part of the ids given to SandOS.Notify, as uids start over.
       session: nil,
       listening: false,
       lost: lost_before(SandOS.Notify.newest()),
       queue: [],
       # {uid, action}: these go first.
       actions: [],
       # The request in progress: {:notif, event}, {:app, event, attributes},
       # {:action, uid}, :check, or :dropped when the notification went meanwhile.
       request: nil,
       timer: nil,
       names: %{},
       told_denied: false,
       # Minutes since the last check, and since the phone last told anything;
       # when it was last known to.
       checked: 0,
       silent: 0,
       heard: nil
     }}
  end

  @impl true
  def handle_cast({:perform, session, uid, action}, %{session: session} = state),
    do: {:noreply, next(%{state | actions: state.actions ++ [{uid, action}]})}

  # Of an earlier connection: the phone does not know it any more.
  def handle_cast({:perform, _, _, _}, state), do: {:noreply, state}

  @impl true
  def handle_info({:sandos_ancs, :found, 0, _}, state) do
    :ok = :sandos_ancs.listen()
    {:noreply, %{ended(state) | session: make_ref()}}
  end

  # Phones other than iPhones do not have it.
  def handle_info({:sandos_ancs, :found, _status, _}, state), do: {:noreply, ended(state)}
  def handle_info({:sandos_ancs, :gone, _, _}, state), do: {:noreply, ended(state)}

  def handle_info({:sandos_ancs, :listening, 0, _}, state) do
    IO.puts("sandos: iPhone notifications on")
    Log.add("iPhone on")
    {:noreply, heard(%{state | listening: true})}
  end

  def handle_info({:sandos_ancs, :listening, status, _}, state) do
    IO.puts("sandos: no iPhone notifications (#{status})")
    {:noreply, denied(state, status)}
  end

  def handle_info({:sandos_ancs, :notification, _, data}, %{session: session} = state)
      when session != nil do
    state = heard(state)

    case Codec.decode_event(data) do
      {:ok, %{event: :removed, uid: uid}} ->
        SandOS.Notify.delete({:ancs, session, uid})
        queue = Enum.reject(state.queue, fn e -> e.uid == uid end)
        {:noreply, drop_request(%{state | queue: queue}, uid)}

      {:ok, event} ->
        {:noreply, next(%{state | queue: enqueue(state.queue, event)})}

      :error ->
        {:noreply, state}
    end
  end

  def handle_info(
        {:sandos_ancs, :notif_attrs, status, <<uid::binary-size(4), data::binary>>},
        %{request: {:notif, %{uid: uid} = event}} = state
      ) do
    if status == 0 do
      {:noreply, got(state, event, Codec.decode_attributes(data))}
    else
      {:noreply, state |> failed(status) |> finished()}
    end
  end

  # Any answer will do: this one is an error.
  def handle_info({:sandos_ancs, :notif_attrs, status, _}, %{request: :check} = state) when status >= 0,
    do: {:noreply, finished(%{state | heard: :erlang.system_time(:second)})}

  # Not even asked: the connection is on its way out.
  def handle_info({:sandos_ancs, :notif_attrs, _, _}, %{request: :check} = state), do: {:noreply, finished(state)}

  def handle_info({:sandos_time, :minute, _}, %{listening: true} = state) do
    state = %{state | checked: state.checked + 1, silent: state.silent + 1}

    cond do
      state.silent >= @silent_for ->
        {:noreply, listen_again(state)}

      state.checked >= @check_every and state.request == nil ->
        :ok = :sandos_ancs.get_notif(@no_uid)
        {:noreply, request(%{state | checked: 0}, :check)}

      true ->
        {:noreply, state}
    end
  end

  def handle_info({:sandos_ancs, :app_attrs, status, data}, %{request: {:app, event, attrs}} = state) do
    name = if status == 0, do: Codec.decode_app_name(data)
    names = if map_size(state.names) >= @max_names, do: %{}, else: state.names
    names = if name, do: Map.put(names, attrs.app_id, name), else: names
    put(state, event, attrs, name)
    {:noreply, finished(%{state | names: names})}
  end

  def handle_info({:sandos_ancs, :performed, status, _}, %{request: {:action, _}} = state) do
    # Without the notification there is nothing left to do.
    if status not in [0, @invalid_parameter], do: IO.puts("sandos: the iPhone did not do it (#{status})")
    {:noreply, finished(state)}
  end

  def handle_info({:sandos_ancs, answer, _, _}, %{request: :dropped} = state)
      when answer in [:notif_attrs, :app_attrs],
      do: {:noreply, finished(state)}

  def handle_info({:timeout, timer, :request}, %{timer: timer} = state) do
    IO.puts("sandos: the iPhone did not answer")
    :sandos_ancs.cancel()
    check? = state.request == :check

    # Better without the name of its app than not at all.
    case state.request do
      {:app, event, attrs} -> put(state, event, attrs, nil)
      _ -> :ok
    end

    state = finished(state)
    {:noreply, if(check?, do: listen_again(state), else: state)}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp heard(state), do: %{state | silent: 0, heard: :erlang.system_time(:second)}

  # The phone then tells of all it has, as on connecting: what came since it
  # was last heard is news.
  defp listen_again(state) do
    IO.puts("sandos: asking the iPhone for its notifications again")
    :ok = :sandos_ancs.listen_again()
    %{state | lost: state.heard, checked: 0, silent: 0}
  end

  # ---- Requests -------------------------------------------------------------

  defp next(%{request: nil, actions: [{uid, action} | actions]} = state) do
    :ok = :sandos_ancs.perform(uid, action)
    request(%{state | actions: actions}, {:action, uid})
  end

  defp next(%{request: nil, queue: [event | queue]} = state) do
    :ok = :sandos_ancs.get_notif(event.uid)
    request(%{state | queue: queue}, {:notif, event})
  end

  defp next(state), do: state

  defp request(state, request) do
    stop_timer(state)
    %{state | request: request, timer: :erlang.start_timer(@timeout_ms, self(), :request)}
  end

  defp finished(state) do
    stop_timer(state)
    next(%{state | request: nil, timer: nil})
  end

  defp stop_timer(%{timer: nil}), do: :ok
  defp stop_timer(%{timer: timer}), do: :erlang.cancel_timer(timer)

  defp drop_request(%{request: {:notif, %{uid: uid}}} = state, uid), do: %{state | request: :dropped}
  defp drop_request(%{request: {:app, %{uid: uid}, _}} = state, uid), do: %{state | request: :dropped}
  defp drop_request(state, _uid), do: state

  defp got(state, event, %{app_id: app_id} = attrs) do
    now = :erlang.system_time(:second)

    case Prefs.left_out(Prefs.of(app_id), attrs, now, SandOS.Time.utc_offset()) do
      nil ->
        named(state, event, attrs)

      why ->
        IO.puts("sandos: notification left out, #{app_id} is #{why}")
        finished(state)
    end
  end

  defp got(state, event, attrs) do
    put(state, event, attrs, nil)
    finished(state)
  end

  defp named(state, event, %{app_id: app_id} = attrs) do
    case state.names do
      %{^app_id => name} ->
        put(state, event, attrs, name)
        finished(state)

      _ ->
        :ok = :sandos_ancs.get_app(app_id)
        request(state, {:app, event, attrs})
    end
  end

  defp put(state, event, attrs, app) do
    now = :erlang.system_time(:second)
    date = Codec.decode_date(Map.get(attrs, :date), SandOS.Time.utc_offset())
    attributes = attrs |> Map.delete(:date) |> Map.put(:app, app)

    item = %{
      id: {:ancs, state.session, event.uid},
      timestamp: date || now,
      attributes: attributes,
      actions: [],
      category: event.category,
      offers: event.actions
    }

    app_id = Map.get(attrs, :app_id)
    prefs = if app_id, do: Prefs.of(app_id)
    # The Pebble app has only the apps the watch told it of.
    if app_id && prefs == nil, do: SandOS.Phone.app_seen(app_id, app || Map.get(attrs, :title) || app_id)

    verdict = verdict(event, date, state.lost, now)
    # Of those known there may be dozens.
    if verdict != :known, do: Log.add(Log.decision(verdict, event, date && now - date))
    SandOS.Notify.insert(Prefs.dress(item, prefs), verdict)
  end

  # The connection, or the service, is gone or starts anew.
  defp ended(state) do
    if state.request != nil, do: :sandos_ancs.cancel()
    stop_timer(state)
    if state.listening, do: Log.add("iPhone gone")
    lost = if state.listening, do: :erlang.system_time(:second), else: state.lost
    %{state | listening: false, lost: lost, session: nil, queue: [], actions: [], request: nil, timer: nil}
  end

  # ---- Errors ---------------------------------------------------------------

  defp failed(state, @invalid_parameter), do: state

  defp failed(state, status) do
    IO.puts("sandos: the iPhone refused a notification (#{status})")
    denied(state, status)
  end

  # iOS answers with an ATT error when the user does not share notifications
  # with this watch. Nothing here can change that: say so, once.
  defp denied(%{told_denied: false} = state, status) when status > 0 do
    SandOS.Notify.insert(%{
      id: :ancs_denied,
      timestamp: :erlang.system_time(:second),
      attributes: %{
        title: "No notifications",
        body:
          "Your iPhone does not share its notifications with this watch. On the iPhone, open " <>
            "Settings, Bluetooth, tap (i) next to this watch and turn on Share System Notifications."
      },
      actions: []
    })

    %{state | told_denied: true}
  end

  defp denied(state, _status), do: state
end
