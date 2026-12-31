defmodule SandOS.Notify.Prefs do
  @moduledoc """
  What the user chose in the Pebble app for each app of an iPhone: whether its
  notifications are shown, filters on their text, their icon, colour and
  vibration. The phone writes them to BlobDB's database 6 (`SandOS.Phone`), and
  `SandOS.Ancs` goes by them, as iOS sends the watch everything.

  An app's choices are a map with only what differs from the default:

    * `:mute` - days without, a bit for each, Sunday the lowest
    * `:until` - none before this time, UTC seconds
    * `:rules` - `{field, case_sensitive?, text}`: none that have the text.
      Field 1 is the title and subtitle, 2 the body, 0 any
    * `:icon` - the number of one of PebbleOS's icons, see `SandOS.Notify.Look`
    * `:color`
    * `:vibe` - on and off, in ms

  They are kept in flash.
  """
  use GenServer

  import Bitwise

  @compile {:no_warn_undefined, :sandos_storage}

  @file_name "sandos-app-prefs"
  @max 300
  # The phone sends all of them in a row, and does not again what we took.
  @write_after_ms 2000

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "The choices for an app, `nil` for one the phone told nothing about."
  def of(app_id), do: GenServer.call(__MODULE__, {:of, app_id})

  @doc "Takes the attributes (`SandOS.Phone.Codec.decode_app_prefs/1`) the phone sent for an app."
  def insert(app_id, attributes), do: GenServer.call(__MODULE__, {:insert, app_id, attributes})
  def delete(app_id), do: GenServer.call(__MODULE__, {:delete, app_id})
  def clear, do: GenServer.call(__MODULE__, :clear)

  @impl true
  def init(_), do: {:ok, %{apps: load(), write: nil}}

  @impl true
  def handle_call({:of, id}, _from, state), do: {:reply, Map.get(state.apps, id), state}

  def handle_call({:insert, id, attributes}, _from, %{apps: apps} = state) do
    if map_size(apps) >= @max and not is_map_key(apps, id) do
      {:reply, {:error, :full}, state}
    else
      # Not a part of the message, which would stay in memory with it.
      {:reply, :ok, changed(state, Map.put(apps, :binary.copy(id), from_attributes(attributes)))}
    end
  end

  def handle_call({:delete, id}, _from, state), do: {:reply, :ok, changed(state, Map.delete(state.apps, id))}
  def handle_call(:clear, _from, state), do: {:reply, :ok, changed(state, %{})}

  @impl true
  def handle_info(:write, state) do
    case :sandos_storage.write_file(@file_name, :erlang.term_to_binary({1, state.apps})) do
      :ok -> IO.puts("sandos: settings of #{map_size(state.apps)} apps kept")
      {:error, errno} -> IO.puts("sandos: cannot keep the settings of apps (#{errno})")
    end

    {:noreply, %{state | write: nil}}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp changed(%{apps: apps} = state, apps), do: state

  defp changed(state, apps),
    do: %{state | apps: apps, write: state.write || :erlang.send_after(@write_after_ms, self(), :write)}

  defp load do
    with {:ok, bin} <- :sandos_storage.read_file(@file_name),
         {1, apps} <- :erlang.binary_to_term(bin) do
      apps
    else
      _ -> %{}
    end
  end

  # ---- Pure -----------------------------------------------------------------

  @doc "The choices in the attributes the phone sent."
  def from_attributes(attributes) do
    Enum.reduce(attributes, %{}, fn attribute, prefs ->
      case attribute do
        {:mute_days, <<days>>} when days != 0 -> Map.put(prefs, :mute, days)
        {:mute_until, <<time::little-32, _::binary>>} when time != 0 -> Map.put(prefs, :until, time)
        {:icon, <<icon::little-32>>} -> Map.put(prefs, :icon, icon &&& 0x7FFFFFFF)
        {:background_color, <<color>>} when color >= 0xC0 -> Map.put(prefs, :color, color)
        {:vibration, <<_count::little-32, times::binary>>} -> put_some(prefs, :vibe, vibe(times, 20))
        {:filters, <<count, rules::binary>>} -> put_some(prefs, :rules, rules(rules, count))
        _ -> prefs
      end
    end)
  end

  defp put_some(prefs, _key, []), do: prefs
  defp put_some(prefs, key, list), do: Map.put(prefs, key, list)

  defp vibe(<<ms::little-32, rest::binary>>, n) when n > 0, do: [min(ms, 10_000) | vibe(rest, n - 1)]
  defp vibe(_, _), do: []

  # Type 1 is a regular expression, which stock does not know either.
  defp rules(<<type, field, case_sensitive, rest::binary>>, count) when count > 0 do
    case :binary.split(rest, <<0>>) do
      [text, rest] when type == 0 ->
        sensitive? = case_sensitive != 0
        text = if sensitive?, do: :binary.copy(text), else: lower(text)
        [{field, sensitive?, text} | rules(rest, count - 1)]

      [_, rest] ->
        rules(rest, count - 1)

      _ ->
        []
    end
  end

  defp rules(_, _), do: []

  @doc """
  Whether a notification with these attributes is to be left out: `:muted`,
  `:filtered` or `nil`. `now` in UTC seconds, `offset` the local time's.
  """
  def left_out(nil, _attributes, _now, _offset), do: nil

  def left_out(prefs, attributes, now, offset) do
    {date, _} = SandOS.Time.to_local(now, offset)
    {y, m, d} = date
    # From Monday, 1, to Sunday, 7.
    day = rem(:calendar.day_of_the_week(y, m, d), 7)

    cond do
      (Map.get(prefs, :mute, 0) >>> day &&& 1) == 1 -> :muted
      Map.get(prefs, :until, 0) > now -> :muted
      Enum.any?(Map.get(prefs, :rules, []), fn rule -> matches?(rule, attributes) end) -> :filtered
      true -> nil
    end
  end

  defp matches?({field, sensitive?, text}, attributes) do
    keys =
      case field do
        0 -> [:title, :subtitle, :body]
        1 -> [:title, :subtitle]
        2 -> [:body]
        _ -> []
      end

    Enum.any?(keys, fn key ->
      value = Map.get(attributes, key) || ""
      has?(if(sensitive?, do: value, else: lower(value)), text)
    end)
  end

  defp has?(_, ""), do: true
  defp has?(value, text), do: :binary.match(value, text) != :nomatch

  # ASCII only, as stock does.
  defp lower(text), do: for(<<c <- text>>, into: "", do: <<if(c in ?A..?Z, do: c + 32, else: c)>>)

  @doc "A notification with the icon, colour and vibration chosen for its app."
  def dress(item, nil), do: item
  def dress(item, prefs), do: Map.merge(item, Map.take(prefs, [:icon, :color, :vibe]))
end
