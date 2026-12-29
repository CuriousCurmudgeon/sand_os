defmodule SandOS.SleepLogTest do
  use ExUnit.Case, async: true
  alias SandOS.SleepLog

  test "idle states as parts of the time between two samples" do
    from = {60_000, [100, 200, 50_000]}
    assert SleepLog.split(from, {160_000, [2_100, 1_200, 142_300]}) == [20, 10, 923]
    assert SleepLog.split(from, from) == [0, 0, 0]
    assert SleepLog.split(:undefined, :undefined) == [0]
  end

  test "causes since the previous sample, the longest first" do
    from = [{{:irq, 46}, 10, 100}, {{:pin, 38}, 2, 40}]
    to = [{{:irq, 46}, 70, 160}, {{:pin, 38}, 2, 40}, {{:pin, 27}, 5, 4_600}]
    assert SleepLog.causes(from, to) == [{{:pin, 27}, 5, 4_600}, {{:irq, 46}, 60, 60}]
  end
end
