defmodule SandOS.Supervisor do
  @moduledoc """
  The root of the system. Services first, then the app manager, which
  depends on all of them.
  """
  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    children = [
      SandOS.Settings,
      SandOS.Time,
      SandOS.Power,
      SandOS.SleepLog,
      SandOS.Display,
      SandOS.Input,
      SandOS.Notify,
      SandOS.Ancs,
      SandOS.Alarm,
      SandOS.Phone,
      SandOS.Bluetooth,
      SandOS.Music,
      {SandOS.Apps, opts}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
