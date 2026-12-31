defmodule SandOS.TouchTest do
  use ExUnit.Case, async: true

  alias SandOS.UI.{Menu, Touch}

  # What a finger along `points` means.
  defp finger([{x, y} | rest]) do
    {last_x, last_y} = List.last([{x, y} | rest])

    events =
      [{:touch, :down, x, y}] ++
        for({x, y} <- rest, do: {:touch, :move, x, y}) ++ [{:touch, :up, last_x, last_y}]

    run(events)
  end

  defp run(events) do
    {meant, state} =
      Enum.reduce(events, {[], Touch.new()}, fn event, {acc, state} ->
        {more, state} = Touch.event(event, state)
        {acc ++ more, state}
      end)

    assert state == Touch.new()
    meant
  end

  test "a finger that hardly moves taps where it came down" do
    assert finger([{50, 60}]) == [{:tap, 50, 60}]
    assert finger([{50, 60}, {55, 64}, {47, 58}]) == [{:tap, 50, 60}]
  end

  test "a drag scrolls with the finger, and back" do
    assert finger([{50, 200}, {50, 180}, {51, 150}, {52, 100}]) == List.duplicate({:scroll, :down}, 4)
    assert finger([{50, 100}, {50, 130}, {50, 100}]) == [{:scroll, :up}, {:scroll, :down}]
    # One that starts upwards stays a scroll.
    assert finger([{50, 100}, {50, 80}, {190, 80}]) == []
  end

  test "swipes" do
    assert finger([{20, 100}, {60, 105}, {150, 130}]) == [{:swipe, :right}]
    assert finger([{180, 100}, {150, 105}, {60, 90}]) == [{:swipe, :left}]
    # Taken back.
    assert finger([{20, 100}, {90, 105}, {30, 100}]) == []
  end

  test "a swipe or drag of which only the ends are seen" do
    assert run([{:touch, :down, 20, 100}, {:touch, :up, 150, 100}]) == [{:swipe, :right}]
    assert run([{:touch, :down, 20, 100}, {:touch, :up, 20, 50}]) == [{:scroll, :down}, {:scroll, :down}]
  end

  test "a palm means nothing" do
    assert run([{:touch, :down, 20, 100}, {:gesture, :palm}, {:touch, :up, 20, 100}]) == []
  end

  test "a menu under a finger" do
    size = {200, 228}
    menu = %{title: "T", items: ~w(a b c d e f g h), selected: 0}
    assert Menu.tap(menu, 10, size) == nil
    assert Menu.tap(menu, 53, size).selected == 0
    assert Menu.tap(menu, 52 + 90, size).selected == 2
    # The rows go down to the edge; on a higher screen there is some rest.
    assert Menu.tap(menu, 227, size).selected == 3
    assert Menu.tap(menu, 229, {200, 230}) == nil
    # Scrolled, the row is another.
    assert Menu.tap(%{menu | selected: 7}, 53, size).selected == 4
    assert Menu.tap(%{menu | items: ["a"]}, 100, size) == nil

    assert Menu.scroll(menu, :up).selected == 0
    assert Menu.scroll(%{menu | selected: 7}, :down).selected == 7
    assert Menu.scroll(%{menu | items: []}, :down).selected == 0
  end
end
