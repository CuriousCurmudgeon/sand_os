defmodule SandOS.SettingsTest do
  use ExUnit.Case, async: true

  alias SandOS.Settings
  alias SandOS.UI.Battery

  test "every default is a choice, and next goes through all of them" do
    for {key, _, choices, default} <- Settings.all() do
      assert List.keymember?(choices, default, 0)
      values = for {v, _} <- choices, do: v
      seen = Enum.scan(values, default, fn _, v -> Settings.next(key, v) end)
      assert Enum.sort(seen) == Enum.sort(values)
      assert List.last(seen) == default
    end
  end

  test "a value that is no longer a choice gives the default" do
    assert Settings.valid(:brightness, 33) == 45
    assert Settings.valid(:brightness, 70) == 70
    assert Settings.valid(:shake_light, false) == false
  end

  test "24 and 12 hours" do
    for {h, h24, h12} <- [{0, "00:05", {"12:05", "AM"}}, {9, "09:05", {"9:05", "AM"}},
                          {12, "12:05", {"12:05", "PM"}}, {23, "23:05", {"11:05", "PM"}}] do
      assert SandOS.Time.clock({h, 5, 0}, :h24) == {h24, ""}
      assert SandOS.Time.clock({h, 5, 0}, :h12) == h12
    end

    assert SandOS.Time.clock_text({17, 5, 0}, :h24) == "17:05"
    assert SandOS.Time.clock_text({17, 5, 0}, :h12) == "5:05 PM"
  end

  test "the battery shows when asked for" do
    low = %{percent: 20, charging: false}
    full = %{percent: 100, charging: false}
    assert Battery.shown?(low, :low)
    refute Battery.shown?(full, :low)
    assert Battery.shown?(full, :always)
    refute Battery.shown?(low, :never)
    refute Battery.shown?(%{percent: nil, charging: false}, :always)
  end
end
