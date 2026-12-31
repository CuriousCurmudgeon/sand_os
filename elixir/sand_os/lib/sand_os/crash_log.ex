defmodule SandOS.CrashLog do
  @moduledoc """
  The last #{8} crashes, kept in flash: of the firmware, which end in a
  restart, and of apps and services, which are started again. For finding what
  went wrong without a console; the Hardware test app shows them.

  They stay on the watch. Stock tells Core Devices of its crashes through the
  Pebble app; ours do not concern them, so nothing here answers the phone.

  A crash says where, and which kind of error. Not the values involved: they
  may be what a notification says.
  """
  use GenServer
  import Bitwise

  @compile {:no_warn_undefined, :sandos_sys}

  @max 8
  @max_frames 4
  @tell_ms 3000

  # In a stack trace of every process, and of no use.
  @plumbing [:gen_server, :proc_lib, GenServer, SandOS.App.Server]

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc """
  The crashes, latest first. Each has `what` crashed, the `reason`, `where` as
  `{module, function}` (or `{"", offset}` in the firmware's image), innermost
  first, the `build`, and how many times in a row (`count`), last at `time`.
  """
  def all, do: GenServer.call(__MODULE__, :all)

  @impl true
  def init(_) do
    stored = for i <- 0..(@max - 1), crash = SandOS.Storage.get({:crash, i}), crash != nil, do: crash
    crashes = Enum.sort(stored, fn a, b -> a.n >= b.n end)
    build = :sandos_sys.build()

    # Once per boot, also when this service was restarted.
    if SandOS.Keep.get(:last_crash_logged, false) do
      {:ok, %{crashes: crashes, build: build}}
    else
      SandOS.Keep.put(:last_crash_logged, true)
      crash = firmware(:sandos_sys.last_crash())
      # Once what shows it is up, too.
      if is_map_key(crash || %{}, :build), do: :erlang.send_after(@tell_ms, self(), {:went_back, crash.build})
      {:ok, log(crash, %{crashes: crashes, build: build})}
    end
  end

  @impl true
  def handle_call(:all, _from, state), do: {:reply, state.crashes, state}

  @impl true
  # From firmware/platform/crash_hook.c
  def handle_info({:sandos_crash, name, class, reason, stack}, state),
    do: {:noreply, log(process(name, class, reason, stack), state)}

  # The bootloader starts this build again: firmware/src/fallback.c
  def handle_info({:went_back, from}, state) do
    IO.puts("sandos: went back from build #{from} to #{state.build}")
    SandOS.Notify.insert(went_back(from, state.build))
    {:noreply, state}
  end

  def handle_info(_, state), do: {:noreply, state}

  @doc "The notification that the build `from` was given up for this one."
  def went_back(from, build) do
    %{
      id: :went_back,
      timestamp: :erlang.system_time(:second),
      attributes: %{
        title: "Older SandOS",
        body: "Build #{from} crashed 3 times. This is build #{build} again. Hardware test, Crashes has more."
      },
      actions: []
    }
  end

  defp log(nil, state), do: state

  defp log(crash, state) do
    crash = Map.merge(%{time: SandOS.Time.now(), build: state.build}, crash)
    crashes = add(crash, state.crashes)
    [latest | _] = crashes
    if store?(latest.count), do: SandOS.Storage.put({:crash, rem(latest.n, @max)}, latest)
    %{state | crashes: crashes}
  end

  @doc "Adds a crash in front, or counts it if it is the latest one again."
  def add(crash, [latest | older] = crashes) do
    if same?(crash, latest),
      do: [%{latest | count: latest.count + 1, time: crash.time} | older],
      else: Enum.slice([Map.merge(crash, %{n: latest.n + 1, count: 1}) | crashes], 0, @max)
  end

  def add(crash, []), do: [Map.merge(crash, %{n: 0, count: 1})]

  defp same?(a, b),
    do: {a.what, a.reason, a.where, a.build} == {b.what, b.reason, b.where, b.build}

  @doc "Whether to write the nth crash in a row: the 1st, 2nd, 4th, 8th... to spare the flash."
  def store?(count), do: (count &&& count - 1) == 0

  @doc "A process that died of an error, or nil if it was only told to stop."
  def process(_name, :exit, reason, _stack) when reason in [:normal, :shutdown], do: nil

  def process(name, _class, reason, stack) do
    frames = if is_list(stack), do: for({m, f, a, info} <- stack, do: {m, f, arity(a), info}), else: []

    %{
      what: short(what(name)),
      reason: short(inspect(reason)),
      where: for(f <- Enum.slice(own(frames), 0, @max_frames), do: frame(f))
    }
  end

  defp what(:undefined), do: "a process"
  defp what(name), do: inspect(name)

  # All of them if there is nothing else.
  defp own(frames) do
    case for({m, _, _, _} = f <- frames, m not in @plumbing, do: f) do
      [] -> frames
      own -> own
    end
  end

  # The arguments themselves for a function without a matching clause.
  defp arity(args) when is_list(args), do: length(args)
  defp arity(n), do: n

  defp frame({m, f, a, info}) do
    line =
      case is_list(info) and List.keyfind(info, :line, 0) do
        {:line, n} -> " line #{n}"
        _ -> ""
      end

    {short(inspect(m)), short("#{f}/#{a}#{line}")}
  end

  defp short(text), do: String.slice(text, 0, 60)

  @doc "What `:sandos_sys.last_crash/0` says, or nil. The numbers are those of firmware/src/crash.h."
  def firmware(:undefined), do: nil

  # Of the build in the other slot, which gave up.
  def firmware({kind, reason, a, b, build}), do: Map.put(firmware({kind, reason, a, b}), :build, build)

  def firmware({kind, reason, a, b}) do
    where = for offset <- [a, b], offset != 0, do: {"", "0x" <> Integer.to_string(offset, 16)}
    %{what: "Firmware", reason: firmware_reason(kind, reason), where: where}
  end

  defp firmware_reason(0, _), do: "crashed 3 times"
  defp firmware_reason(1, 0), do: "stack overflow"
  defp firmware_reason(1, 1), do: "memory fault"
  defp firmware_reason(1, 2), do: "bus fault"
  defp firmware_reason(1, 3), do: "usage fault"
  defp firmware_reason(1, _), do: "hard fault"
  defp firmware_reason(2, _), do: "panic"
  defp firmware_reason(3, _), do: "abort"
  defp firmware_reason(4, _), do: "a thread hung"
  defp firmware_reason(5, _), do: "SandOS stopped"
  defp firmware_reason(6, _), do: "hung: watchdog"
  defp firmware_reason(kind, _), do: "kind #{kind}"
end
