defmodule SandOS do
  @moduledoc """
  The watch OS: starts the system supervision tree and never returns.

  The image's entry module (see `elixir/watch`) calls `SandOS.run/1` with the
  built-in watchface and apps:

      SandOS.run(watchface: Clock.Digital, apps: [SysInfo])
  """

  @doc "Starts the system and blocks forever."
  def run(opts) do
    {:ok, _sup} = SandOS.Supervisor.start_link(opts)
    IO.puts("sandos: system up")
    receive do
      :never -> :ok
    end
  end
end
