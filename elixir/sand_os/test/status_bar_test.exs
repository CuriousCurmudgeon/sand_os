defmodule SandOS.StatusBarTest do
  use ExUnit.Case, async: true

  alias SandOS.Status
  alias SandOS.UI.{Icon, StatusBar}

  @battery %{percent: 80, charging: false}
  @status %{time: {9, 5, 0}, battery: @battery, phone_away?: false, quiet?: false}

  defp icons(commands), do: for({:icon, x, _, shape, _} <- commands, do: {x, shape})

  test "the time, and icons only for what is so" do
    plain = StatusBar.draw(@status, 200, 0xFF, :h24)
    assert Enum.any?(plain, &match?({:text, _, _, 200, "09:05", _, 0xFF, :center}, &1))
    assert icons(plain) == []

    assert [{x, away}] = icons(StatusBar.draw(%{@status | phone_away?: true}, 200, 0xFF, :h24))
    assert away == Icon.shape(:phone_away, 16)

    both = StatusBar.draw(%{@status | phone_away?: true, quiet?: true}, 200, 0xFF, :h24)
    assert [{^x, moon}, {_, ^away}] = icons(both)
    assert moon == Icon.shape(:moon, 16)
  end

  test "nothing before anything is known, and no battery without a reading" do
    assert StatusBar.draw(%{@status | time: nil}, 200, 0xFF) == []
    assert [{:text, _, _, _, "9:05 AM", _, _, _}] = StatusBar.draw(%{@status | battery: %{percent: nil}}, 200, 0xFF, :h12)
  end

  test "seconds do not change the status" do
    day = {2026, 12, 31}
    assert Status.at(@status, {day, {9, 5, 1}}) == Status.at(@status, {day, {9, 5, 59}})
    assert Status.at(@status, {day, {9, 6, 0}}).time == {9, 6, 0}
  end

  test "every icon is as large as it says" do
    for path <- Path.wildcard(Path.expand("../icons/*.icon", __DIR__)) do
      <<w, h, pixels::binary>> = File.read!(path)
      assert byte_size(pixels) == div(w + 3, 4) * h
      [name, size] = path |> Path.basename(".icon") |> String.split("-")
      assert {w, h} == {String.to_integer(size), String.to_integer(size)}
      assert Icon.shape(String.to_atom(name), w) == File.read!(path)
    end
  end

  test "an app's own icon, and one we do not have" do
    own = <<4, 1, 0xE4>>
    assert Icon.draw(own, 1, 2, 0xC0) == {:icon, 1, 2, own, 0xC0}
    assert Icon.shape(:no_such) == Icon.shape(:app)
  end

  test "every app of ours has a picture" do
    for app <- [SandOS.Notify.App, SandOS.Weather.App, SandOS.Power.Menu, SandOS.Watchfaces, SandOS.Timeline.App] do
      assert Icon.shape(SandOS.App.icon(app)) != Icon.shape(:app)
    end

    for type <- 0..8, do: assert(Icon.shape(SandOS.Weather.icon(type), 48) != Icon.shape(:app))
  end
end
