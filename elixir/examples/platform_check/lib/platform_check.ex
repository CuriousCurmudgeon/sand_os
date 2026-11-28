defmodule PlatformCheck do
  @moduledoc """
  M2 platform checks, run on the watch (or the emulator) as the whole
  system: wall clock ticks from a kernel work queue, timers, 10,000 spawned
  processes and the VM heap coming back to its baseline.

  Prints one line per check and `platform_check: PASS` or `FAIL`.
  """

  @compile {:no_warn_undefined, [:pos_time, :atomvm, :pos_debug]}

  def start do
    checks = [
      {"timers", &timers/0},
      {"wall clock ticks", &ticks/0},
      {"spawn 10000 processes", &spawn_stress/0},
      {"event queue", &events/0}
    ]

    results =
      for {name, fun} <- checks do
        result =
          try do
            fun.()
          catch
            kind, reason -> {:error, {kind, reason}}
          end

        IO.puts("#{name}: #{format(result)}")
        result
      end

    verdict = if Enum.all?(results, &match?({:ok, _}, &1)), do: "PASS", else: "FAIL"
    IO.puts("platform_check: #{verdict}")
    :ok
  end

  defp format({:ok, detail}), do: "ok (#{detail})"
  defp format({:error, reason}), do: "FAILED #{inspect(reason)}"

  # 50 timers with shuffled delays fire in the order of their deadlines
  # (the time each was set plus its delay), and never early.
  defp timers do
    t0 = now()
    delays = for i <- 1..50, do: rem(i * 37, 50) * 4 + 10

    deadlines =
      for d <- delays do
        deadline = now() - t0 + d
        :erlang.send_after(d, self(), {:timer, deadline})
        deadline
      end

    fired = for _ <- deadlines, do: receive_timer(t0)
    in_order? = fired == :lists.keysort(1, fired)
    early = Enum.filter(fired, fn {deadline, at} -> at < deadline end)

    cond do
      not in_order? -> {:error, {:out_of_order, inversions(fired)}}
      early != [] -> {:error, {:early, early}}
      true -> {:ok, "50 timers in deadline order, worst lateness #{worst_lateness(fired)} ms"}
    end
  end

  # Neighbours that arrived in the wrong order, with their arrival times.
  defp inversions([{d1, a1}, {d2, a2} | rest]) when d1 > d2,
    do: [{{d1, a1}, {d2, a2}} | inversions([{d2, a2} | rest])]

  defp inversions([_ | rest]), do: inversions(rest)
  defp inversions([]), do: []

  defp receive_timer(t0) do
    receive do
      {:timer, deadline} -> {deadline, now() - t0}
    after
      2000 -> throw(:timer_missing)
    end
  end

  defp worst_lateness(fired), do: fired |> Enum.map(fn {d, at} -> at - d end) |> :lists.max()

  # Seconds ticks come from pbl_wallclock_work on the system work queue,
  # through the scheduler's event queue.
  defp ticks do
    :ok = :pos_time.start_ticks(1)
    ts = for _ <- 1..3, do: receive_tick()
    :ok = :pos_time.stop_ticks(1)

    stray =
      receive do
        {:pos_tick, 1, _} -> :stray
      after
        1500 -> :none
      end

    [a, b, c] = ts

    cond do
      b - a != 1 or c - b != 1 -> {:error, {:not_consecutive, ts}}
      stray != :none -> {:error, :tick_after_stop}
      true -> {:ok, "3 ticks at #{a}..#{c}, none after stop"}
    end
  end

  defp receive_tick do
    receive do
      {:pos_tick, 1, utc} -> utc
    after
      2500 -> throw(:tick_missing)
    end
  end

  # 10,000 processes, 100 alive at a time, each allocating and collecting
  # garbage. The VM heap must come back to where it started.
  defp spawn_stress do
    # Warm up: the first batch loads modules and resolves imports, which
    # stay (they are caches, not leaks). Then take the baseline.
    run_batches(1..1)
    settle()
    before = vm_heap()
    seq = :pos_debug.heap_trace_seq()
    t0 = now()

    total = run_batches(1..100)

    elapsed = now() - t0
    settle()
    after_ = vm_heap()
    leaked_allocs = after_[:allocs] - before[:allocs]
    leaked_bytes = after_[:used] - before[:used]

    cond do
      total != expected_total() ->
        {:error, {:wrong_total, total}}

      leaked_allocs > 2 or leaked_bytes > 2048 ->
        :pos_debug.heap_trace_dump(seq)
        {:error, {:leak, leaked_allocs, leaked_bytes}}

      true ->
        {:ok,
         "#{elapsed} ms, heap peak #{after_[:high_water]} B, " <>
           "after #{leaked_allocs} allocs / #{leaked_bytes} B vs before"}
    end
  end

  defp run_batches(batches) do
    Enum.reduce(batches, 0, fn batch, acc ->
      parent = self()

      pids =
        for i <- 1..100 do
          spawn(fn -> send(parent, {:sum, self(), work(batch * 100 + i)}) end)
        end

      acc + Enum.reduce(pids, 0, fn pid, sum -> receive_sum(pid) + sum end)
    end)
  end

  # Let exiting processes finish dying, then collect our own garbage.
  defp settle do
    Process.sleep(50)
    :erlang.garbage_collect()
  end

  defp work(n) do
    list = for i <- 1..100, do: i * n
    :erlang.garbage_collect()
    Enum.reduce(list, 0, &+/2)
  end

  # sum over n of sum(1..100) * n
  defp expected_total, do: 5050 * div((101 + 10100) * 10000, 2)

  defp receive_sum(pid) do
    receive do
      {:sum, ^pid, s} -> s
    after
      5000 -> throw(:worker_missing)
    end
  end

  defp events do
    ev = :erlang.system_info(:pos_events)

    if ev[:lost] == 0,
      do: {:ok, "0 lost, deepest #{ev[:max_queue_depth]} of #{ev[:capacity]}"},
      else: {:error, {:lost_events, ev}}
  end

  defp vm_heap, do: :erlang.system_info(:pos_vm_heap)
  defp now, do: :erlang.monotonic_time(:millisecond)
end
