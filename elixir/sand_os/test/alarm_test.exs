defmodule SandOS.AlarmTest do
  use ExUnit.Case, async: true

  alias SandOS.Alarm

  # A Friday
  defp at(day \\ 1, h, m), do: Alarm.minutes({{2027, 1, day}, {h, m, 30}})
  defp alarm(days, on \\ true), do: {1, {7, 30}, days, on}

  test "rings in its minute, once" do
    assert Alarm.due?(alarm(:daily), at(7, 29), at(7, 30))
    refute Alarm.due?(alarm(:daily), at(7, 30), at(7, 30))
    refute Alarm.due?(alarm(:daily), at(7, 30), at(7, 31))
    refute Alarm.due?(alarm(:daily), at(7, 28), at(7, 29))
    refute Alarm.due?(alarm(:daily, false), at(7, 29), at(7, 30))
  end

  test "one whose time came during a restart still rings, but not one that did, nor long after" do
    due? = fn seen, now -> Alarm.due?(alarm(:daily), Alarm.from_start(seen, now), now) end
    assert due?.(at(6, 0), at(7, 30))
    assert due?.(at(6, 0), at(7, 32))
    assert due?.(at(6, 0), at(7, 44))
    refute due?.(at(6, 0), at(7, 45))
    refute due?.(at(7, 30), at(7, 32))
    refute due?.(nil, at(7, 32))
    assert due?.(nil, at(7, 30))
    refute due?.(at(9, 0), at(7, 32))
  end

  test "on its days" do
    for {days, rings} <- [once: 1..7, daily: 1..7, weekdays: [1, 4, 5, 6, 7], weekends: [2, 3]], day <- 1..7 do
      assert Alarm.due?(alarm(days), at(day, 7, 29), at(day, 7, 30)) == day in rings
      assert SandOS.Time.day_name({2027, 1, day}) in ["Saturday", "Sunday"] == day in [2, 3]
    end
  end

  test "a jump ahead over it, also past midnight, still rings; a clock that was wrong does not" do
    assert Alarm.due?(alarm(:daily), Alarm.from(at(7, 10), at(8, 10)), at(8, 10))
    late = {1, {23, 50}, :daily, true}
    assert Alarm.due?(late, at(1, 23, 40), at(2, 0, 10))
    refute Alarm.due?(alarm(:daily), Alarm.from(at(6, 0), at(9, 0)), at(9, 0))
    refute Alarm.due?({1, {23, 50}, :weekends, true}, at(1, 23, 40), at(2, 0, 10))
  end

  test "a clock set back looks from there on" do
    from = Alarm.from(at(8, 0), at(7, 0))
    refute Alarm.due?(alarm(:daily), from, at(7, 0))
    assert Alarm.due?(alarm(:daily), Alarm.from(at(7, 29), at(7, 30)), at(7, 30))
  end

  test "a snoozed alarm rings when its time came, also after a while off, but not days later" do
    refute Alarm.pending_due?({at(7, 40), {7, 30}, 0}, at(7, 39))
    assert Alarm.pending_due?({at(7, 40), {7, 30}, 0}, at(7, 40))
    assert Alarm.pending_due?({at(7, 40), {7, 30}, 0}, at(8, 0))
    refute Alarm.pending_due?({at(1, 7, 40), {7, 30}, 0}, at(3, 7, 40))
    refute Alarm.pending_due?(nil, at(7, 40))
  end

  test "setting the time goes around" do
    assert SandOS.UI.TimePicker.change({23, 0}, :hour, 1) == {0, 0}
    assert SandOS.UI.TimePicker.change({0, 0}, :minute, -1) == {0, 59}
  end

  test "on chosen days" do
    weekends = for day <- 1..7, Alarm.due?(alarm(:weekends), at(day, 7, 29), at(day, 7, 30)), do: day
    assert weekends == for(day <- 1..7, Alarm.due?(alarm([7, 6]), at(day, 7, 29), at(day, 7, 30)), do: day)
    [saturday, _] = weekends
    monday = saturday + 2
    assert Alarm.due?(alarm([1]), at(monday, 7, 29), at(monday, 7, 30))
    refute Alarm.due?(alarm([1]), at(saturday, 7, 29), at(saturday, 7, 30))
  end

  test "days have a name" do
    assert Alarm.days([]) == :once
    assert Alarm.days([7, 6]) == :weekends
    assert Alarm.days([5, 1, 3]) == [1, 3, 5]
    assert Alarm.App.days_name([1, 3, 5]) == "Mo We Fr"
    assert Alarm.App.days_name([3]) == "Wednesday"
    assert Alarm.App.days_name([1, 2, 3, 6]) == "4 days"
  end

  test "what can be chosen, whatever it was" do
    assert for(days <- [:once, :daily, :weekdays, :weekends, [1, 3]], do: Alarm.App.ring(days)) == [0, 1, 2, 3, 4]
    # Choosing days starts from those it has.
    for days <- [:once, :daily, :weekdays, :weekends, [1, 3]], do: assert(Alarm.days(Alarm.App.chosen(days)) == days)
  end
end

defmodule SandOS.StorageTest do
  use ExUnit.Case

  alias SandOS.Storage

  test "what is damaged counts as not there" do
    assert Storage.load("f", []) == []
    :ok = Storage.save("f", [1, 2])
    assert Storage.load("f", []) == [1, 2]
    :sandos_storage.write_file("f", <<131, 104, 2, 97>>)
    assert Storage.load("f", []) == []
    :sandos_storage.put(:erlang.term_to_binary(:key), "")
    assert Storage.get(:key, :default) == :default
  end
end
