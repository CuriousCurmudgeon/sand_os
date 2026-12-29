defmodule SysInfo do
  @moduledoc """
  System information, refreshed every second. Opening it also prints the
  threads' stacks and the kernel heap on the console.
  """
  use SandOS.App, name: "System"

  @compile {:no_warn_undefined, :sandos_debug}

  alias SandOS.UI.Color

  def init(_arg) do
    # Counts how often System was opened, across reboots.
    :ok = SandOS.Storage.put(:sysinfo_opened, SandOS.Storage.get(:sysinfo_opened, 0) + 1)
    :ok = SandOS.Time.subscribe(:second)
    :sandos_debug.print_threads()
    {:ok, sample()}
  end

  def handle_info({:sandos_time, :second, _}, _), do: {:ok, sample()}
  def handle_info(_, state), do: {:ok, state}

  def handle_input(_event, state), do: {:ok, state}

  defp sample do
    vm = :erlang.system_info(:sandos_vm_heap)
    kernel = :erlang.system_info(:sandos_kernel_heap)
    events = :erlang.system_info(:sandos_events)

    %{
      uptime_s: div(:erlang.monotonic_time(:millisecond), 1000),
      vm_used: vm[:used],
      vm_size: vm[:size],
      vm_peak: vm[:high_water],
      kernel_used: kernel[:used],
      kernel_size: kernel[:size],
      processes: :erlang.system_info(:process_count),
      lost_events: events[:lost],
      opened: SandOS.Storage.get(:sysinfo_opened, 0),
      battery: SandOS.Power.battery()
    }
  end

  def render(s) do
    {w, _} = SandOS.Display.size()

    rows = [
      {"Battery", battery_text(s.battery)},
      {"Uptime", "#{s.uptime_s} s"},
      {"VM heap", "#{kib(s.vm_used)} / #{kib(s.vm_size)} KiB"},
      {"VM peak", "#{kib(s.vm_peak)} KiB"},
      {"Kernel heap", "#{kib(s.kernel_used)} / #{kib(s.kernel_size)} KiB"},
      {"Processes", "#{s.processes}"},
      {"Lost events", "#{s.lost_events}"},
      {"Opened", "#{s.opened} times"}
    ]

    header = [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.vivid_cerulean()},
      {:text, 0, 2, w, "System", :gothic_24_bold, Color.white(), :center}
    ]

    body =
      rows
      |> Enum.with_index()
      |> Enum.flat_map(fn {{label, value}, i} ->
        y = 36 + i * 24

        [
          {:text, 6, y, value, :gothic_18_bold, Color.black()},
          {:text, 6, y + 14, w - 12, label, :gothic_14, Color.dark_gray(), :right}
        ]
      end)

    header ++ body
  end

  defp battery_text(%{percent: nil}), do: "unknown"

  defp battery_text(b) do
    charging = if b.charging, do: ", charging", else: ""
    "#{b.percent}% (#{b.millivolts} mV#{charging})"
  end

  defp kib(bytes), do: div(bytes + 512, 1024)
end
