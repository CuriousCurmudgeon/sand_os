defmodule Pos.Phone.CodecTest do
  # Vectors from libpebble2's own serialization (PebbleOS's .venv).
  use ExUnit.Case, async: true
  import Bitwise
  alias Pos.Phone.Codec

  defp hex(s), do: Base.decode16!(s, case: :lower)

  test "ping and pong" do
    assert Codec.decode(0x07D1, hex("00deadbeef00")) == {:ping, 0xDEADBEEF}
    assert Codec.encode({:pong, 0xDEADBEEF}) == {0x07D1, hex("01deadbeef")}
  end

  test "time" do
    assert Codec.decode(0x0B, hex("00")) == :get_time

    assert Codec.decode(0x0B, hex("036b0ad53cfed410416d65726963612f4e65775f596f726b")) ==
             {:set_utc, 1_795_872_060, -300 * 60, "America/New_York"}

    assert Codec.encode({:time, 1_795_854_060}) == {0x0B, hex("016b0a8eec")}
  end

  test "version request and response" do
    assert Codec.decode(0x10, hex("00")) == :version_request

    info = %{
      version: "v0.1.0-pos",
      commit: "abc1234",
      timestamp: 1,
      hw_platform: 0xF5,
      board: "qemu_emery",
      serial: "POS000000001",
      bt_address: <<1, 2, 3, 4, 5, 6>>,
      language: "en_US",
      capabilities: [:run_state, :blob_db_version]
    }

    {0x10, payload} = Codec.encode({:version_response, info})
    # command, 2 firmwares of 47 bytes, bootloader 4, board 9, serial 12,
    # bt 6, resources 8, language 6, lang version 2, caps 8, 1 + 2 + 2
    assert byte_size(payload) == 1 + 2 * 47 + 4 + 9 + 12 + 6 + 8 + 6 + 2 + 8 + 5
    <<1, 1::32, tag::binary-32, _::binary>> = payload
    assert String.trim_trailing(tag, <<0>>) == "v0.1.0-pos"
  end

  test "capability bits" do
    assert Codec.capability_bits([]) == 0
    assert Codec.capability_bits([:run_state, :blob_db_version]) == 1 + (1 <<< 22)
  end
end
