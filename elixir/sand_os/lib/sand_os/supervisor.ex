defmodule SandOS.Supervisor do
  @moduledoc """
  The root of the system. Services first, then the app manager, which
  depends on all of them, and what changes what it shows. Each restarts alone;
  what the others need it to remember is in `SandOS.Keep`.
  """
  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    SandOS.Keep.new()

    children = [
      SandOS.Settings,
      SandOS.Time,
      SandOS.CrashLog,
      SandOS.Power,
      SandOS.SleepLog,
      SandOS.Display,
      SandOS.Input,
      SandOS.Notify,
      SandOS.Notify.Prefs,
      SandOS.Ancs,
      SandOS.Alarm,
      SandOS.Timeline,
      SandOS.Phone,
      SandOS.Bluetooth,
      SandOS.Status,
      SandOS.Music,
      {SandOS.Apps, opts},
      SandOS.Power.Low
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
