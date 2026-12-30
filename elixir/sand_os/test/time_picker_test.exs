defmodule SandOS.TimePickerTest do
  use ExUnit.Case

  alias SandOS.UI.TimePicker

  defp press(p, button), do: TimePicker.input(p, {:button, button, :pressed})

  test "the hour, then the minutes" do
    {:ok, p} = TimePicker.new({23, 0}) |> press(:up)
    {:ok, p} = TimePicker.input(p, {:button, :up, :released})
    {:ok, p} = press(p, :select)
    {:ok, p} = press(p, :down)
    assert {:done, {0, 59}} = press(p, :select)
    # Back to the hour, then out.
    {:ok, p} = TimePicker.back(p)
    assert p.part == :hour
    assert TimePicker.back(p) == :close
  end

  test "held it goes on, until let go" do
    {:ok, p} = TimePicker.new({7, 0}) |> press(:up)
    assert_receive {:time_picker, :up} = message, 600
    p = TimePicker.info(p, message)
    assert p.time == {9, 0}
    {:ok, p} = TimePicker.input(p, {:button, :up, :released})
    refute_receive {:time_picker, _}, 150
    # One that was on its way.
    assert TimePicker.info(p, message) == p
  end

  test "a finger turns it, and a tap goes on" do
    {:ok, p} = TimePicker.new({7, 0}) |> TimePicker.input({:scroll, :down})
    assert p.time == {8, 0}
    {:ok, p} = TimePicker.input(p, {:tap, 10, 10})
    assert {:done, {8, 0}} = TimePicker.input(p, {:tap, 10, 10})
  end
end
