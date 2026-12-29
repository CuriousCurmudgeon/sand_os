defmodule SandOS.AppMessageTest do
  use ExUnit.Case, async: true
  alias SandOS.Phone.AppMessage
  alias SandOS.UI

  @uuid AppMessage.uuid("250203db-957c-4b1f-9116-075ea289d4c5")

  test "uuid text to bytes" do
    assert <<0x25, 0x02, 0x03, 0xDB, _::binary-size(11), 0xC5>> = @uuid
  end

  test "push round trip: strings, int32, bytes" do
    dict = %{10000 => "Sprint 4", 10001 => -3, 10002 => {:bytes, <<1, 2>>}}
    payload = AppMessage.encode_push(7, @uuid, dict)
    assert AppMessage.decode(payload) == {:push, 7, @uuid, dict}
  end

  test "push as libpebble2 encodes it: uint8, int16, cstring" do
    tuples =
      <<10005::little-32, 2, 1::little-16, 200>> <>
        <<10006::little-32, 3, 2::little-16, -2::little-signed-16>> <>
        <<10007::little-32, 1, 4::little-16, "abc", 0>>

    payload = <<1, 9>> <> @uuid <> <<3>> <> tuples
    assert AppMessage.decode(payload) == {:push, 9, @uuid, %{10005 => 200, 10006 => -2, 10007 => "abc"}}
  end

  test "acks and garbage" do
    assert AppMessage.decode(<<0xFF, 3>>) == {:ack, 3}
    assert AppMessage.decode(<<0x7F, 3>>) == {:nack, 3}
    assert AppMessage.decode(<<1, 9>> <> @uuid <> <<2, 1, 2>>) == {:invalid, 9}
    assert AppMessage.encode_ack(5) == <<0xFF, 5>>
  end

  # One pixel per character.
  defp m(t), do: length(:unicode.characters_to_list(t))

  test "fit cuts with an ellipsis" do
    assert UI.fit("short", nil, 10, &m/1) == "short"
    assert UI.fit("Ada Lovelace", nil, 6, &m/1) == "Ada L…"
  end

  test "wrap breaks at spaces and ellipsizes the last line" do
    assert UI.wrap("the quick brown fox", nil, 10, 100, &m/1) == ["the quick", "brown fox"]
    assert UI.wrap("the quick brown fox jumps", nil, 10, 2, &m/1) == ["the quick", "brown fox…"]
    assert UI.wrap("supercalifragilistic", nil, 8, 100, &m/1) == ["superca…"]
  end
end
