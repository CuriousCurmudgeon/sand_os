defmodule Pos.Supervisor do
  @moduledoc """
  The root of the system. Services first, then the app manager, which
  depends on all of them.
  """
  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    children = [
      Pos.Time,
      Pos.Power,
      Pos.SleepLog,
      Pos.Display,
      Pos.Input,
      Pos.Notify,
      Pos.Phone,
      {Pos.Apps, opts}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
