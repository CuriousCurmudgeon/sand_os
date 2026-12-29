defmodule SandOS.PureTest do
  # Pure helpers only: these run on the host BEAM with `mix test`.
  use ExUnit.Case, async: true

  alias SandOS.UI.Color

  test "two_digits pads to two digits" do
    assert SandOS.UI.two_digits(0) == "00"
    assert SandOS.UI.two_digits(7) == "07"
    assert SandOS.UI.two_digits(42) == "42"
  end

  test "colors are opaque ARGB2222" do
    assert Color.black() == 0xC0
    assert Color.white() == 0xFF
    assert Color.rgb(3, 2, 0) == 0xF8
  end

  test "day and month names" do
    assert SandOS.Time.day_name({2026, 11, 28}) == "Saturday"
    assert SandOS.Time.day_name({2026, 11, 30}) == "Monday"
    assert SandOS.Time.month_name(1) == "January"
    assert SandOS.Time.month_name(12) == "December"
  end

  test "local time is UTC plus the offset" do
    # 2026-11-28 13:21:00 UTC
    utc = 1_795_872_060
    assert SandOS.Time.to_local(utc, 0) == {{2026, 11, 28}, {13, 21, 0}}
    assert SandOS.Time.to_local(utc, -5 * 3600) == {{2026, 11, 28}, {8, 21, 0}}
    assert SandOS.Time.to_local(utc, 14 * 3600) == {{2026, 11, 29}, {3, 21, 0}}
  end
end

defmodule SandOS.Power.BatteryTest do
  use ExUnit.Case, async: true
  alias SandOS.Power.Battery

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

defmodule SandOS.UI.MenuTest do
  use ExUnit.Case, async: true
  alias SandOS.UI.Menu

  test "moving wraps around" do
    m = %{title: "t", items: ["a", "b", "c"], selected: 0}
    assert Menu.move(m, :up, nil).selected == 2
    assert Menu.move(m, :down, nil).selected == 1
    assert m |> Menu.move(:down, nil) |> Menu.move(:down, nil) |> Menu.move(:down, nil) == m
  end

  test "scrolling keeps the selection in view" do
    # 4 rows fit on 200x228
    assert Menu.visible_rows({200, 228}) == 4
    assert Menu.first_row(0, 4, 10) == 0
    assert Menu.first_row(5, 4, 10) == 4
    assert Menu.first_row(9, 4, 10) == 6
    assert Menu.first_row(2, 4, 3) == 0
  end

  test "renders a row per visible item, the selection highlighted" do
    cmds = Menu.render(%{title: "Apps", items: ["a", "b"], selected: 1}, {200, 228})
    texts = for {:text, _, _, label, :gothic_24_bold, _} <- cmds, do: label
    assert texts == ["a", "b"]
  end
end
