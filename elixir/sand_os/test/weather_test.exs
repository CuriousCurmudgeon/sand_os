defmodule SandOS.WeatherTest do
  use ExUnit.Case, async: true

  alias SandOS.Weather
  alias SandOS.Weather.App

  defp record(name, phrase, here \\ 0) do
    strings = <<byte_size(name)::little-16, name::binary, byte_size(phrase)::little-16, phrase::binary>>

    <<3, -3::little-signed-16, 5, 1::little-16, -7::little-signed-16, 7, 0x7FFF::little-16, 0x7FFF::little-16,
      1_798_538_976::little-32, here, byte_size(strings)::little-16, strings::binary>>
  end

  test "a record" do
    assert {:ok, place} = Weather.decode(record("Oslo", "Heavy snow", 1))

    assert place == %{
             name: "Oslo", here?: true, updated: 1_798_538_976, now: -3, says: "Heavy snow", type: 5,
             today: {1, -7}, tomorrow: {7, nil, nil}
           }

    assert {:ok, %{says: "Snow"}} = Weather.decode(record("Oslo", ""))
    assert Weather.decode(<<4, record("Oslo", "")::binary>>) == :error
    assert Weather.decode(<<3, 1, 2>>) == :error
  end

  test "a long name is cut between characters" do
    {:ok, %{name: name}} = Weather.decode(record("a" <> String.duplicate("ø", 40), ""))
    assert byte_size(name) == 59
    assert String.valid?(name)
  end

  test "the place the phone is at comes first, each is there once" do
    place = fn name, here? -> %{name: name, here?: here?} end
    stored = [] |> Weather.put(1, place.("Oslo", false)) |> Weather.put(2, place.("Bergen", false))
    stored = stored |> Weather.put(3, place.("Tromsø", true)) |> Weather.put(1, place.("Oslo S", false))
    assert for({_, p} <- stored, do: p.name) == ["Tromsø", "Bergen", "Oslo S"]
  end

  test "texts" do
    assert App.range(24, -1) == "24° / -1°"
    assert App.range(nil, 3) == "--° / 3°"
    assert App.range(nil, nil) == ""
    assert App.ago(4 * 3600) == "4 h old"
    assert App.ago(3 * 86_400) == "3 days old"
  end
end
