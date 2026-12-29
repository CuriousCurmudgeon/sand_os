defmodule Devtools.HardwareTestTest do
  use ExUnit.Case, async: true
  import Devtools.HardwareTest, only: [adjust: 3, epoch: 1, step: 3, percent: 2, zone: 2, zone_text: 1, current_text: 1, asleep_text: 1, split_text: 1, seconds: 1, cause_text: 1, charge_text: 1]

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

  test "time zones and currents" do
    assert zone(0, -1) == -1800
    assert zone(14 * 3600, 1) == 14 * 3600
    assert zone_text(-18_000) == "UTC-05:00"
    assert zone_text(-1800) == "UTC-00:30"
    assert zone_text(19_800) == "UTC+05:30"
    assert split_text([20, 31, 923]) == "92.3  2.6"
    assert split_text([999]) == "99.9  0.1"
    assert charge_text(:unknown) == "not charging"
    assert charge_text(:constant_current) == "charging"
    assert seconds(4_620) == "4.6"
    assert cause_text({:pin, 27}) == "touch"
    assert cause_text({:pin, 35}) == "button"
    assert cause_text({:irq, 63}) == "irq 63"
    assert cause_text({:aon, 7}) == "stuck: BT irq"
    assert asleep_text(973) == "asleep 97.3% since boot"
    assert current_text(12_345) == "using 12.3 mA"
    assert current_text(-50_000) == "charging at 50.0 mA"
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
