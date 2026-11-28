defmodule Hello do
  @moduledoc """
  M1 smoke test: prints, spawns, sends messages and sleeps on a timer.
  """

  @compile {:no_warn_undefined, :atomvm}

  def start do
    IO.puts("hello from Elixir on #{:atomvm.platform()}")

    parent = self()

    pids =
      for n <- 1..10 do
        spawn(fn ->
          receive do
            :go -> send(parent, {:done, n * n})
          end
        end)
      end

    Enum.each(pids, &send(&1, :go))
    sum = collect(length(pids), 0)
    IO.puts("sum of squares 1..10 = #{sum}")

    t0 = System.monotonic_time(:millisecond)
    Process.sleep(250)
    t1 = System.monotonic_time(:millisecond)
    IO.puts("slept #{t1 - t0} ms")

    squares = 1..5 |> Enum.map(&(&1 * &1)) |> Enum.filter(&(rem(&1, 2) == 1))
    IO.puts("odd squares: #{inspect(squares)}")

    IO.puts("float: #{:erlang.float_to_binary(1.5)} #{1.0 / 3}")
    IO.puts("hello done")
    :ok
  end

  defp collect(0, acc), do: acc

  defp collect(n, acc) do
    receive do
      {:done, x} -> collect(n - 1, acc + x)
    end
  end
end
