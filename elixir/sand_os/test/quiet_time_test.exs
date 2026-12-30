defmodule SandOS.QuietTimeTest do
  use ExUnit.Case

  alias SandOS.QuietTime
  alias SandOS.QuietTime.App

  @set %{by_hand: nil, daily: true, from: {22, 0}, to: {7, 0}}

  defp at(h, m, day \\ 1), do: {{2026, 12, day}, {h, m, 0}}

  # How the time reads is a setting.
  setup do
    start_supervised!(%{id: SandOS.Settings, start: {SandOS.Settings, :start_link, [[]]}})
    :ok
  end

  test "daily hours over midnight, and within a day" do
    on = for h <- [21, 22, 23, 0, 6, 7, 12], do: QuietTime.on?(@set, at(h, 0))
    assert on == [false, true, true, true, true, false, false]

    nap = %{@set | from: {13, 0}, to: {14, 30}}
    assert for({h, m} <- [{12, 59}, {13, 0}, {14, 29}, {14, 30}], do: QuietTime.on?(nap, at(h, m))) ==
             [false, true, true, false]

    refute QuietTime.on?(%{@set | daily: false}, at(23, 0))
    assert QuietTime.on?(%{@set | from: {7, 0}}, at(12, 0))
  end

  test "turned on by hand it stays on until turned off" do
    set = QuietTime.toggle(@set, at(12, 0))
    assert QuietTime.on?(set, at(12, 0))
    assert QuietTime.on?(set, at(12, 0, 5))
    set = QuietTime.toggle(set, at(13, 0, 5))
    refute QuietTime.on?(set, at(13, 0, 5))
    assert QuietTime.on?(set, at(23, 0, 5))
  end

  test "turned off within the daily hours it is on again the next night" do
    set = QuietTime.toggle(@set, at(23, 0))
    refute QuietTime.on?(set, at(23, 30))
    refute QuietTime.on?(set, at(6, 59, 2))
    assert QuietTime.on?(set, at(22, 0, 2))

    after_midnight = QuietTime.toggle(@set, at(1, 0, 2))
    refute QuietTime.on?(after_midnight, at(6, 59, 2))
    assert QuietTime.on?(after_midnight, at(22, 0, 2))
    # And on by hand in between.
    assert QuietTime.on?(QuietTime.toggle(set, at(23, 30)), at(23, 30))
  end

  test "new hours count at once" do
    # The daily hours were off.
    set = QuietTime.set_time(%{@set | daily: false}, :from, {11, 0})
    assert %{daily: true, from: {11, 0}, to: {7, 0}} = set
    assert QuietTime.on?(set, at(12, 0))
    # Turned off by hand in the hours before.
    set = QuietTime.toggle(set, at(12, 0))
    refute QuietTime.on?(set, at(12, 0))
    assert set |> QuietTime.set_time(:from, {11, 30}) |> QuietTime.on?(at(12, 0))
    # Turned on by hand it stays on.
    set = QuietTime.toggle(@set, at(12, 0))
    assert set |> QuietTime.set_time(:from, {21, 0}) |> QuietTime.on?(at(12, 0))
  end

  test "the lines" do
    s = %{set: @set, selected: 2, editing: nil}
    assert App.menu(s, true).items == ["Now: on", "Daily: on", "From 22:00", "To 07:00"]
  end
end
