defmodule CrashCheck do
  @moduledoc """
  Checks in the emulator that crashes are kept (`SandOS.CrashLog`): crashes a
  process and an app, then the firmware in three ways, each of which reboots,
  and at last reboots as usual. The log itself tells the boots apart. Run by
  tools/crash-check.sh, which looks the firmware's addresses up.
  """

  @compile {:no_warn_undefined, [:sandos_sys, :sandos_debug]}

  def start do
    spawn(&check/0)
    SandOS.run(watchface: CrashCheck.Face, apps: [])
  end

  defp check do
    Process.sleep(2000)
    crashes = SandOS.CrashLog.all()

    case for(%{what: "Firmware", reason: r} <- crashes, do: r) do
      [] ->
        elixir()
        :sandos_debug.crash(:fault)

      ["usage fault"] ->
        :sandos_debug.crash(:panic)

      ["panic", "usage fault"] ->
        :sandos_debug.crash(:abort)

      ["abort", "panic", "usage fault"] ->
        if SandOS.Storage.get(:rebooted) == nil do
          for %{what: "Firmware"} = c <- crashes, do: IO.puts("crash_check: #{c.reason}: #{where(c)}")
          SandOS.Storage.put(:rebooted, true)
          :sandos_sys.reboot(:normal)
        end

        # The app's were kept, and a plain reboot is no crash.
        verdict(length(crashes) == 6)

      other ->
        IO.inspect(other)
        verdict(false)
    end
  end

  defp elixir do
    spawn(fn -> raise "a secret" end)
    Process.sleep(500)
    send(elem(SandOS.Apps.front(), 1), :crash)
    Process.sleep(500)
    send(elem(SandOS.Apps.front(), 1), :crash)
    Process.sleep(500)
    [app, process] = SandOS.CrashLog.all()
    # Dies of its limit, alone.
    send(elem(SandOS.Apps.front(), 1), :eat)
    Process.sleep(2000)
    [%{what: "CrashCheck.Face", reason: ":out_of_memory"}, _, _] = SandOS.CrashLog.all()
    IO.puts("crash_check: app: #{app.what} #{app.reason} x#{app.count}: #{where(app)}")
    IO.puts("crash_check: process: #{process.what} #{process.reason}: #{where(process)}")
  end

  defp where(crash), do: Enum.join(for({m, f} <- crash.where, do: m <> " " <> f), ", ")

  defp verdict(ok), do: IO.puts("crash_check: #{if ok, do: "PASS", else: "FAIL"}")
end

defmodule CrashCheck.Face do
  @moduledoc "A watchface that crashes when told to."
  use SandOS.App, type: :watchface, name: "Check"

  def init(_), do: {:ok, 0}
  def handle_info(:crash, state), do: {:ok, broken({state, "a secret"})}
  def handle_info(:eat, _), do: {:ok, grow([])}
  def handle_info(_, state), do: {:ok, state}
  def render(_), do: [{:fill, SandOS.UI.Color.black()}]

  defp grow(acc), do: grow([:erlang.make_tuple(64, 0) | acc])

  defp broken({n, _} = value) do
    {:other, _} = value
    n + 1
  end
end
