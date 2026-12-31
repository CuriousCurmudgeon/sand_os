defmodule SandOS.Notify do
  @moduledoc """
  Notifications from the phone, newest first, at most 20. They
  come from the Pebble app (BlobDB's notification database, `SandOS.Phone`) or
  from iOS itself (`SandOS.Ancs`). A new one pops up and, but for quiet time
  (`SandOS.QuietTime`), vibrates.

  A notification is a map: `:id`, `:timestamp`, `:attributes` (`:title`,
  `:subtitle`, `:body`, `:app`, ...) and `:actions`; `:icon`, `:color` and
  `:vibe` if the user chose them for its app (`SandOS.Notify.Prefs`).

  They are kept in flash, for after a restart. So is the time of the newest one
  an iPhone told of, by which `SandOS.Ancs` knows what came in the meantime.

  `subscribe/0` gets `{:sandos_notify, :removed, id}` and
  `{:sandos_notify, :changed, id, item}`, whose item may have a new id.
  """
  use GenServer

  @max 20
  @file_name "sandos-notify"
  @newest {:notify, :newest}
  # Several in a row are one write.
  @write_after_ms 5000

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc """
  Adds a notification, or changes the one it is already here as. A new one
  vibrates and pops up with `:alert`, is only listed with `:quiet`, and is
  left out with `:known`.
  """
  def insert(item, how \\ :alert), do: GenServer.call(__MODULE__, {:insert, item, how})
  def delete(id), do: GenServer.call(__MODULE__, {:delete, id})
  def clear, do: GenServer.call(__MODULE__, :clear)

  @doc "All notifications, newest first."
  def list, do: GenServer.call(__MODULE__, :list)

  def get(id), do: GenServer.call(__MODULE__, {:get, id})

  @doc "Deletes a notification that the user is done with, on an iPhone too."
  def dismiss(item) do
    if :negative in offers(item), do: SandOS.Ancs.perform(item.id, :negative)
    delete(item.id)
  end

  @doc "What an iPhone offers to do about it: `:positive`, `:negative`."
  def offers(item), do: Map.get(item, :offers, [])

  @doc "Whether the phone is ringing."
  def call?(item), do: Map.get(item, :category) == :incoming_call

  @doc "When the newest notification of an iPhone was posted, listed still or not. In UTC seconds, or nil."
  def newest, do: SandOS.Storage.get(@newest)

  def subscribe, do: GenServer.call(__MODULE__, {:subscribe, self()})

  @impl true
  def init(_) do
    {:ok,
     %{
       items: SandOS.Storage.load(@file_name, []),
       newest: newest(),
       subs: SandOS.Keep.pids({:notify, :subs}),
       write: nil
     }}
  end

  @impl true
  def handle_call({:insert, item, how}, _from, state) do
    {items, what} = put(state.items, item, how)

    case what do
      :new ->
        {title, _, _} = summary(item)
        IO.puts("sandos: notification from #{title}#{if how == :quiet, do: " (quiet)"}")

        cond do
          how != :alert ->
            :ok

          # It vibrates by itself, until answered.
          call?(item) ->
            SandOS.Apps.open_async(SandOS.Notify.Call)

          true ->
            unless SandOS.QuietTime.on?() do
              SandOS.Power.vibrate(Map.get(item, :vibe, :double))
              SandOS.Power.light_on()
            end

            SandOS.Apps.open_async(SandOS.Notify.Popup)
        end

      {:changed, id} ->
        IO.puts("sandos: notification changed")
        tell(state, {:sandos_notify, :changed, id, item})

      :left_out ->
        :ok
    end

    {:reply, :ok, state |> seen(item) |> changed(items)}
  end

  def handle_call({:delete, id}, _from, state) do
    if Enum.any?(state.items, fn i -> i.id == id end) do
      IO.puts("sandos: notification removed")
      tell(state, {:sandos_notify, :removed, id})
    end

    {:reply, :ok, changed(state, Enum.reject(state.items, fn i -> i.id == id end))}
  end

  def handle_call(:clear, _from, state) do
    for i <- state.items, do: tell(state, {:sandos_notify, :removed, i.id})
    {:reply, :ok, changed(state, [])}
  end

  def handle_call(:write_now, _from, state) do
    if state.write, do: :erlang.cancel_timer(state.write)
    {:reply, :ok, if(state.write, do: write(state), else: state)}
  end

  def handle_call(:list, _from, state), do: {:reply, state.items, state}

  def handle_call({:get, id}, _from, state),
    do: {:reply, Enum.find(state.items, fn i -> i.id == id end), state}

  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
    {:reply, :ok, put_subs(state, [pid | state.subs])}
  end

  @impl true
  def handle_info({:DOWN, _, :process, pid, _}, state),
    do: {:noreply, put_subs(state, List.delete(state.subs, pid))}

  def handle_info(:write, state), do: {:noreply, write(state)}
  def handle_info(_, state), do: {:noreply, state}

  defp write(state) do
    SandOS.Storage.save(@file_name, to_keep(state.items))
    if state.newest != newest(), do: SandOS.Storage.put(@newest, state.newest)
    %{state | write: nil}
  end

  defp seen(state, item) do
    case newer(state.newest, item, :erlang.system_time(:second)) do
      newest when newest == state.newest -> state
      newest -> write_later(%{state | newest: newest})
    end
  end

  @doc "The time of the newest, with this notification. Not one ahead of the clock: what comes until then would count as seen."
  def newer(newest, %{id: {:ancs, _, _}, timestamp: time}, now), do: max(newest || 0, min(time, now))
  def newer(newest, _item, _now), do: newest

  defp put_subs(state, subs) do
    SandOS.Keep.put({:notify, :subs}, subs)
    %{state | subs: subs}
  end

  defp changed(%{items: items} = state, items), do: state

  defp changed(state, items), do: write_later(%{state | items: items})

  defp write_later(state),
    do: %{state | write: state.write || :erlang.send_after(@write_after_ms, self(), :write)}

  @doc """
  What of the notifications is worth keeping: a call is over by then, and the
  connection an iPhone's belong to, by which it knows them, is gone.
  """
  def to_keep(items) do
    for i <- items, not call?(i) do
      case i do
        %{id: {:ancs, _, uid}} -> Map.merge(i, %{id: {:ancs, :kept, {i.timestamp, uid}}, offers: []})
        _ -> i
      end
    end
  end

  defp tell(state, message), do: for(pid <- state.subs, do: send(pid, message))

  @doc """
  The list with a notification added: `{items, :new}`, `{items, {:changed, id}}`
  if it was there as `id`, or `{items, :left_out}`.
  """
  def put(items, item, how) do
    case Enum.find(items, fn i -> same?(i, item) end) do
      nil when how == :known -> {items, :left_out}
      nil -> {Enum.slice([item | items], 0, @max), :new}
      %{id: id} -> {Enum.map(items, fn i -> if i.id == id, do: item, else: i end), {:changed, id}}
    end
  end

  # An iPhone numbers its notifications anew on every connection.
  defp same?(%{id: id}, %{id: id}), do: true

  defp same?(%{id: {:ancs, s1, _}} = a, %{id: {:ancs, s2, _}} = b) when s1 != s2,
    do: a.timestamp == b.timestamp and a.attributes == b.attributes

  defp same?(_, _), do: false

  @doc "The lines a notification shows: who, about what, the text."
  def summary(%{attributes: a}) do
    {Map.get(a, :title) || Map.get(a, :sender) || Map.get(a, :app) || "Notification", Map.get(a, :subtitle),
     Map.get(a, :body)}
  end
end
