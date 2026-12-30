defmodule SandOS.LowBatteryTest do
  use ExUnit.Case, async: true

  alias SandOS.Power.{Low, LowFace, Warning}

  # What was done at each of the battery's percentages.
  defp actions(batteries) do
    {actions, _} =
      Enum.map_reduce(batteries, Low.new(), fn battery, state ->
        {percent, plugged} = if is_tuple(battery), do: battery, else: {battery, false}
        Low.next(%{percent: percent, charging: plugged, plugged: plugged}, state)
      end)

    actions
  end

  test "warns once at 10 and at 5 percent, then low power at 4" do
    assert actions([12, 11, 10, 9, 10, 11, 10, 6, 5, 5, 4, 3, 5]) ==
             [nil, nil, :warn, nil, nil, nil, nil, nil, :warn, nil, {:low, true}, nil, nil]
  end

  test "a jump over both warns once" do
    assert actions([50, 5, 5]) == [nil, :warn, nil]
    assert actions([50, 3]) == [nil, {:low, true}]
  end

  test "the charger ends it, and it starts again after" do
    assert actions([4, {4, true}, 4]) == [{:low, true}, {:low, false}, {:low, true}]
    assert actions([10, {11, true}, 10]) == [:warn, nil, :warn]
  end

  test "an unknown battery changes nothing" do
    assert actions([nil, 10, nil, 10]) == [nil, :warn, nil, nil]
  end

  test "the screens draw" do
    assert [{:fill, _} | _] = Warning.draw(10, {200, 228})
    assert [{:fill, _} | _] = LowFace.draw({{2026, 1, 1}, {9, 5, 0}}, {200, 228})
  end
end
