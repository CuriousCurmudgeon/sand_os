defmodule SandOS.Keep do
  @moduledoc """
  What a service must still know after it crashed and was restarted: who
  subscribed, which app is in front. A service puts it here on every change
  and gets it back in `init/1`; those who depend on it notice nothing.

  Keep only what others cannot be asked for again, not the whole state, which
  may be what crashed the service. The table belongs to `SandOS.Supervisor`
  and is gone after a reboot; `SandOS.Storage` is for what must last.
  """

  @doc "Creates the table. It lives as long as the caller."
  def new, do: :ets.new(__MODULE__, [:named_table, :public, :set])

  def put(key, value) do
    :ets.insert(__MODULE__, {key, value})
    :ok
  end

  def get(key, default) do
    case :ets.lookup(__MODULE__, key) do
      [{_, value}] -> value
      [] -> default
    end
  end

  @doc """
  Kept pids, monitored again. For one that died meanwhile `:DOWN` comes right
  away, so services need not look for those.
  """
  def pids(key) do
    pids = get(key, [])
    for pid <- pids, do: Process.monitor(pid)
    pids
  end
end
