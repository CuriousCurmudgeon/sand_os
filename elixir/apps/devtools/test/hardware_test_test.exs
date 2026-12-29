defmodule Devtools.HardwareTestTest do
  use ExUnit.Case, async: true
  import Devtools.HardwareTest, only: [adjust: 3, epoch: 1, step: 3, percent: 2]

  test "setting the clock wraps each field within its range" do
    t = {{2026, 12, 31}, {23, 59, 30}}
    assert adjust(t, :hour, 1) == {{2026, 12, 31}, {0, 59, 0}}
    assert adjust(t, :minute, 1) == {{2026, 12, 31}, {23, 0, 0}}
    assert adjust(t, :day, 1) == {{2026, 12, 1}, {23, 59, 30}}
    assert adjust(t, :month, 1) == {{2026, 1, 31}, {23, 59, 30}}
    assert adjust(t, :month, -1) == {{2026, 11, 30}, {23, 59, 30}}
    assert adjust({{2000, 1, 1}, {0, 0, 0}}, :hour, -1) == {{2000, 1, 1}, {23, 0, 0}}
    assert adjust({{2000, 1, 1}, {0, 0, 0}}, :year, -1) == {{2000, 1, 1}, {0, 0, 0}}
    assert adjust({{2028, 2, 29}, {0, 0, 0}}, :year, 1) == {{2029, 2, 28}, {0, 0, 0}}
  end

  test "epoch, steps and percents" do
    assert epoch({{1970, 1, 1}, {0, 0, 0}}) == 0
    assert epoch({{2026, 11, 28}, {13, 21, 0}}) == 1_795_872_060
    assert step(0, :up, 6) == 5
    assert step(5, :down, 6) == 0
    assert percent(100, :up) == 100
    assert percent(0, :down) == 0
  end
end
