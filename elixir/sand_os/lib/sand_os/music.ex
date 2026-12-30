defmodule SandOS.Music do
  @moduledoc """
  What plays on the phone, and commands for it: the Apple Media Service of an
  iPhone (`:sandos_ams`). The Pebble app has no part in it.

  The phone tells of changes only while someone subscribes, which costs both
  batteries: do so while the user looks at it. `subscribe/0` gets
  `{:sandos_music, info}` with `t:info/0` on every change.
  """
  use GenServer

  @compile {:no_warn_undefined, :sandos_ams}

  @typedoc """
  * `:available` - a phone with a media service is connected
  * `:title`, `:artist`, `:album` - `""` if there is none
  * `:duration` - in seconds, 0 if unknown
  * `:playing` - whether it plays
  * `:elapsed`, `:at` - seconds into the track at the monotonic time `:at`,
    in seconds: see `elapsed/2`
  * `:volume` - 0 to 100, `nil` if unknown
  """
  @type info :: map()

  @nothing %{title: "", artist: "", album: "", duration: 0, playing: false, elapsed: 0, at: 0, volume: nil}

  @commands %{toggle: 2, next: 3, previous: 4, volume_up: 5, volume_down: 6}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "Changes from now on, for as long as the caller lives. Returns the current `t:info/0`."
  def subscribe, do: GenServer.call(__MODULE__, {:subscribe, self()})

  @doc "`:toggle` (play or pause), `:next`, `:previous`, `:volume_up` or `:volume_down`."
  def command(name), do: GenServer.cast(__MODULE__, {:command, Map.fetch!(@commands, name)})

  def nothing, do: Map.put(@nothing, :available, false)

  @doc "Seconds into the track at monotonic time `now`, in seconds."
  def elapsed(info, now) do
    elapsed = if info.playing, do: info.elapsed + now - info.at, else: info.elapsed
    if info.duration > 0, do: min(elapsed, info.duration), else: elapsed
  end

  # Entities and their attributes, as in PebbleOS's pbl/bluetooth/ams.h.
  @player 0
  @track 2

  @doc "`info` with an update of the phone's taken in, received at `now`."
  def update(info, <<@player, 1, _flags, value::binary>>, now) do
    # State, rate and elapsed time. Some write decimals with a comma: then
    # there are more parts, and we cannot tell them apart.
    case :binary.split(value, ",", [:global]) do
      [state, _rate, elapsed] -> %{info | playing: state == "1", elapsed: decimal(elapsed, 1), at: now}
      _ -> info
    end
  end

  def update(info, <<@player, 2, _flags, value::binary>>, _now), do: %{info | volume: decimal(value, 100)}
  def update(info, <<@track, 0, _flags, value::binary>>, _now), do: %{info | artist: value}
  def update(info, <<@track, 1, _flags, value::binary>>, _now), do: %{info | album: value}
  def update(info, <<@track, 2, _flags, value::binary>>, _now), do: %{info | title: value}
  def update(info, <<@track, 3, _flags, value::binary>>, _now), do: %{info | duration: decimal(value, 1)}
  def update(info, _, _now), do: info

  @doc "A decimal number times 1 or 100, rounded down; 0 if it is none."
  def decimal(text, times) do
    {whole, fraction} =
      case :binary.split(text, ".") do
        [whole, fraction] -> {whole, fraction}
        [whole] -> {whole, ""}
      end

    case times do
      1 -> digits(whole)
      100 -> digits(whole) * 100 + digits(binary_part(fraction <> "00", 0, 2))
    end
  end

  defp digits(text), do: digits(text, 0)
  defp digits(<<d, rest::binary>>, n) when d in ?0..?9, do: digits(rest, n * 10 + d - ?0)
  defp digits(_, n), do: n

  @impl true
  def init(_) do
    :ok = :sandos_ams.subscribe()
    {:ok, %{info: nothing(), subs: SandOS.Keep.pids({:music, :subs})}}
  end

  @impl true
  def handle_call({:subscribe, pid}, _from, state) do
    Process.monitor(pid)
    # What we had is old: the phone tells all of it again.
    if state.subs == [], do: listen(state.info, true)
    {:reply, state.info, put_subs(state, [pid | state.subs])}
  end

  @impl true
  def handle_cast({:command, command}, state) do
    if state.info.available, do: :sandos_ams.command(command)
    {:noreply, state}
  end

  @impl true
  def handle_info({:sandos_ams, :found, status, _}, state) do
    info = %{nothing() | available: status == 0}
    if info.available, do: IO.puts("sandos: the phone tells what plays")
    if state.subs != [], do: listen(info, true)
    {:noreply, changed(%{state | info: info})}
  end

  def handle_info({:sandos_ams, :gone, _, _}, state), do: {:noreply, changed(%{state | info: nothing()})}

  def handle_info({:sandos_ams, :update, _, data}, state) do
    info = update(state.info, data, now())
    {:noreply, if(info == state.info, do: state, else: changed(%{state | info: info}))}
  end

  def handle_info({:sandos_ams, what, status, _}, state) do
    if status != 0, do: IO.puts("sandos: music: #{what} failed (#{status})")
    {:noreply, state}
  end

  def handle_info({:DOWN, _, :process, pid, _}, state) do
    subs = List.delete(state.subs, pid)
    if subs == [], do: listen(state.info, false)
    {:noreply, put_subs(state, subs)}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp put_subs(state, subs) do
    SandOS.Keep.put({:music, :subs}, subs)
    %{state | subs: subs}
  end

  defp listen(%{available: true}, on), do: :sandos_ams.listen(on)
  defp listen(_, _), do: :ok

  defp changed(state) do
    for pid <- state.subs, do: send(pid, {:sandos_music, state.info})
    state
  end

  def now, do: :erlang.monotonic_time(:second)
end
