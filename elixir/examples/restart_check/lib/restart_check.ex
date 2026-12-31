defmodule RestartCheck do
  @moduledoc """
  Checks in the emulator that the watch goes on when a service crashes: kills
  each in turn, then looks whether the watchface still ticks and draws, the
  buttons still open and close the launcher, and nothing was left behind.
  Run by tools/restart-check.sh.
  """

  @compile {:no_warn_undefined, :sandos_debug}

  @services [
    SandOS.Settings,
    SandOS.Ancs,
    SandOS.Alarm,
    SandOS.Timeline,
    SandOS.Music,
    SandOS.Display,
    SandOS.Input,
    SandOS.Time,
    SandOS.Power,
    SandOS.SleepLog,
    SandOS.CrashLog,
    SandOS.Notify,
    SandOS.Phone,
    SandOS.Bluetooth,
    SandOS.Status,
    SandOS.Apps
  ]

  def start do
    spawn(&check/0)
    SandOS.run(watchface: RestartCheck.Face, apps: [])
  end

  defp check do
    Process.register(self(), :restart_check)
    Process.sleep(3000)
    first = works?("before")
    processes = :erlang.system_info(:process_count)

    ok =
      for service <- @services do
        # With an app open, the harder case
        press(:select)
        Process.exit(Process.whereis(service), :kill)
        Process.sleep(500)
        app = still_open?(service)
        fine = works?(inspect(service)) and app
        left = :erlang.system_info(:process_count) - processes
        if left > 0, do: IO.puts("restart_check: #{inspect(service)}: #{left} processes left behind: FAILED")
        fine and left <= 0
      end

    IO.puts("restart_check: #{if first and Enum.all?(ok), do: "PASS", else: "FAIL"}")
  end

  # The app that was open stays, and gets the back button. Not when the
  # app manager itself crashed, which starts over with the watchface.
  defp still_open?(SandOS.Apps), do: true

  defp still_open?(service) do
    open = match?({SandOS.Launcher, _}, SandOS.Apps.front())
    press(:back)
    closed = match?({RestartCheck.Face, _}, SandOS.Apps.front())
    unless open and closed, do: IO.puts("restart_check: #{inspect(service)}: open app: FAILED (open #{open}, closed #{closed})")
    # So that the next service is judged by itself
    unless closed, do: Process.exit(Process.whereis(SandOS.Apps), :kill)
    unless closed, do: Process.sleep(500)
    open and closed
  catch
    _, _ -> false
  end

  defp works?(what) do
    frames = SandOS.Display.frames()
    ticks = ticks?()
    draws = SandOS.Display.frames() > frames
    before = SandOS.Apps.front()
    press(:select)
    opened = SandOS.Apps.front()
    press(:back)
    closed = SandOS.Apps.front()
    buttons = match?({{RestartCheck.Face, _}, {SandOS.Launcher, _}, {RestartCheck.Face, _}}, {before, opened, closed})

    ok = ticks and buttons and draws
    detail = if ok, do: "ok", else: "FAILED (ticks #{ticks}, buttons #{buttons}, draws #{draws})"
    IO.puts("restart_check: #{what}: #{detail}")
    ok
  catch
    kind, reason ->
      IO.puts("restart_check: #{what}: FAILED #{inspect({kind, reason})}")
      false
  end

  defp ticks? do
    flush()

    receive do
      :tick -> true
    after
      1500 -> false
    end
  end

  defp flush do
    receive do
      :tick -> flush()
    after
      0 -> :ok
    end
  end

  defp press(button) do
    :ok = :sandos_debug.button(button, true)
    Process.sleep(100)
    :ok = :sandos_debug.button(button, false)
    Process.sleep(200)
  end
end

defmodule RestartCheck.Face do
  @moduledoc "A watchface that says when it ticks."
  use SandOS.App, type: :watchface, name: "Check"

  alias SandOS.UI.Color

  def init(_) do
    :ok = SandOS.Time.subscribe(:second)
    {:ok, 0}
  end

  def handle_info({:sandos_time, :second, _}, n) do
    send(:restart_check, :tick)
    {:ok, n + 1}
  end

  def handle_info(_, n), do: {:ok, n}

  def render(n) do
    {w, _} = SandOS.Display.size()
    [{:fill, Color.black()}, {:text, 0, 90, w, Integer.to_string(n), :gothic_28_bold, Color.white(), :center}]
  end
end
