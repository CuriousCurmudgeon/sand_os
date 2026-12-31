defmodule SandOS.Restart do
  @moduledoc """
  Restarts the watch or turns it off, after having the services write what they
  have not yet: a pin the phone sent once does not come again.
  """

  @compile {:no_warn_undefined, :sandos_sys}

  # Those that write to flash with a delay.
  @services [SandOS.Notify, SandOS.Notify.Prefs, SandOS.Timeline]
  @timeout_ms 3000

  @doc "Restarts, into SandOS or the recovery firmware."
  def restart(into \\ :normal) when into in [:normal, :recovery] do
    write()
    :sandos_sys.reboot(into)
  end

  def power_off do
    write()
    :sandos_sys.power_off()
  end

  # One that hangs or is down must not keep the watch from restarting.
  defp write do
    for service <- @services do
      try do
        GenServer.call(service, :write_now, @timeout_ms)
      catch
        _, _ -> IO.puts("sandos: #{inspect(service)} could not write")
      end
    end
  end
end
