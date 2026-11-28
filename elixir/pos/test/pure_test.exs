defmodule Pos.PureTest do
  # Pure helpers only: these run on the host BEAM with `mix test`.
  use ExUnit.Case, async: true

  alias Pos.UI.Color

  test "two_digits pads to two digits" do
    assert Pos.UI.two_digits(0) == "00"
    assert Pos.UI.two_digits(7) == "07"
    assert Pos.UI.two_digits(42) == "42"
  end

  test "colors are opaque ARGB2222" do
    assert Color.black() == 0xC0
    assert Color.white() == 0xFF
    assert Color.rgb(3, 2, 0) == 0xF8
  end

  test "day and month names" do
    assert Pos.Time.day_name({2026, 11, 28}) == "Saturday"
    assert Pos.Time.day_name({2026, 11, 30}) == "Monday"
    assert Pos.Time.month_name(1) == "January"
    assert Pos.Time.month_name(12) == "December"
  end

  test "local time is UTC plus the offset" do
    # 2026-11-28 13:21:00 UTC
    utc = 1_795_872_060
    assert Pos.Time.to_local(utc, 0) == {{2026, 11, 28}, {13, 21, 0}}
    assert Pos.Time.to_local(utc, -5 * 3600) == {{2026, 11, 28}, {8, 21, 0}}
    assert Pos.Time.to_local(utc, 14 * 3600) == {{2026, 11, 29}, {3, 21, 0}}
  end
end

defmodule Pos.Power.BatteryTest do
  use ExUnit.Case, async: true
  alias Pos.Power.Battery

  test "the ends of the curve" do
    assert Battery.percent(4300) == 100
    assert Battery.percent(4200) == 100
    assert Battery.percent(3300) == 0
    assert Battery.percent(3000) == 0
  end

  test "points of the curve and between them" do
    assert Battery.percent(3800) == 58
    assert Battery.percent(3850) == 65
    assert Battery.percent(3725) == 43
  end

  test "monotonic" do
    ps = for mv <- 3000..4300//10, do: Battery.percent(mv)
    assert ps == Enum.sort(ps)
  end
end
