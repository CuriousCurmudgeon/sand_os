defmodule SysInfo do
  @moduledoc "System information, refreshed every second."
  use Pos.App, name: "System"

  alias Pos.UI.Color

  def init(_arg) do
    # Counts how often System was opened, across reboots.
    :ok = Pos.Storage.put(:sysinfo_opened, Pos.Storage.get(:sysinfo_opened, 0) + 1)
    :ok = Pos.Time.subscribe(:second)
    {:ok, sample()}
  end

  def handle_info({:pos_time, :second, _}, _), do: {:ok, sample()}
  def handle_info(_, state), do: {:ok, state}

  def handle_input(_event, state), do: {:ok, state}

  defp sample do
    vm = :erlang.system_info(:pos_vm_heap)
    kernel = :erlang.system_info(:pos_kernel_heap)
    events = :erlang.system_info(:pos_events)

    %{
      uptime_s: div(:erlang.monotonic_time(:millisecond), 1000),
      vm_used: vm[:used],
      vm_size: vm[:size],
      vm_peak: vm[:high_water],
      kernel_used: kernel[:used],
      kernel_size: kernel[:size],
      processes: :erlang.system_info(:process_count),
      lost_events: events[:lost],
      opened: Pos.Storage.get(:sysinfo_opened, 0),
      battery: Pos.Power.battery()
    }
  end

  def render(s) do
    {w, _} = Pos.Display.size()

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

    header ++ rows_commands(rows, 36, w, [])
  end

  defp rows_commands([], _y, _w, acc), do: :lists.reverse(acc)

  defp rows_commands([{label, value} | rest], y, w, acc) do
    acc = [
      {:text, 6, y, value, :gothic_18_bold, Color.black()},
      {:text, 6, y + 14, w - 12, label, :gothic_14, Color.dark_gray(), :right}
      | acc
    ]

    rows_commands(rest, y + 24, w, acc)
  end

  defp battery_text(%{percent: nil}), do: "unknown"

  defp battery_text(b) do
    charging = if b.charging, do: ", charging", else: ""
    "#{b.percent}% (#{b.millivolts} mV#{charging})"
  end

  defp kib(bytes), do: div(bytes + 512, 1024)
end
