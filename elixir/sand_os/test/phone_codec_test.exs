defmodule SandOS.Phone.CodecTest do
  # Vectors from libpebble2's own serialization (PebbleOS's .venv).
  use ExUnit.Case, async: true
  import Bitwise
  alias SandOS.Phone.Codec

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
      version: "v0.1.0-sandos",
      commit: "abc1234",
      timestamp: 1,
      slot: 0,
      recovery: {"v4.9.0", "def5678", 2},
      hw_platform: 0xF5,
      board: "qemu_pebble/m33",
      serial: "POS000000001",
      bt_address: <<1, 2, 3, 4, 5, 6>>,
      language: "en_US",
      capabilities: [:run_state, :blob_db_version]
    }

    {0x10, payload} = Codec.encode({:version_response, info})
    # command, 2 firmwares of 47 bytes, bootloader 4, board 9, serial 12,
    # bt 6, resources 8, language 6, lang version 2, caps 8, 1 + 2 + 2
    assert byte_size(payload) == 1 + 2 * 47 + 4 + 9 + 12 + 6 + 8 + 6 + 2 + 8 + 5
    <<1, 1::32, tag::binary-32, _::binary-8, flags, _::binary-2, 2::32, "v4.9.0", 0, _::binary>> = payload
    assert String.trim_trailing(tag, <<0>>) == "v0.1.0-sandos"
    assert flags == 0b1100

    for {slot, expected} <- [{1, 0b0100}, {:undefined, 0}] do
      {0x10, <<_::binary-45, flags, _::binary>>} = Codec.encode({:version_response, %{info | slot: slot}})
      assert flags == expected
    end
  end

  test "the colour of the case" do
    assert Codec.decode(0x1389, hex("0009") <> "mfg_color") == :color_request
    assert Codec.decode(0x1389, hex("0003") <> "abc") == :registry_request
    assert Codec.encode({:color, 36}) == {0x1389, hex("010400000024")}
    assert Codec.encode(:registry_error) == {0x1389, hex("ff")}
  end

  test "capability bits" do
    assert Codec.capability_bits([]) == 0
    assert Codec.capability_bits([:run_state, :blob_db_version]) == 1 + (1 <<< 22)
  end
end

defmodule SandOS.Phone.BlobDBTest do
  use ExUnit.Case, async: true
  alias SandOS.Phone.Codec

  defp hex(s), do: Base.decode16!(s, case: :lower)

  @key Base.decode16!("11111111222233334444555555555555", case: :lower)
  @item Base.decode16!(
          "11111111222233334444555555555555000000000000000000000000000000003cd50a6b00000100000139000401010500416c6963650404002d0000000312004c756e6368206174206e6f6f6e3f20e29895020500506c616e730004010107004469736d697373",
          case: :lower
        )

  test "insert, delete and clear" do
    assert {:blob_insert, 0x1234, 4, @key, @item} =
             Codec.decode(0xB1DB, hex("0134120410") <> @key <> hex("6700") <> @item)

    assert Codec.decode(0xB1DB, hex("0435120410") <> @key) == {:blob_delete, 0x1235, 4, @key}
    assert Codec.decode(0xB1DB, hex("05361204")) == {:blob_clear, 0x1236, 4}
  end

  test "response" do
    assert Codec.encode({:blob_response, 0x1234, :success}) == {0xB1DB, hex("341201")}
  end

  test "a notification from libpebble2" do
    assert {:ok, item} = Codec.decode_timeline_item(@item)
    assert item.id == @key
    assert item.type == :notification
    assert item.timestamp == 1_795_872_060
    assert item.attributes.title == "Alice"
    assert item.attributes.subtitle == "Plans"
    assert item.attributes.body == "Lunch at noon? ☕"
    assert item.attributes.tiny_icon == <<45, 0, 0, 0>>
    assert [%{id: 0, type: :dismiss, attributes: %{title: "Dismiss"}}] = item.actions
  end

  test "garbage is an error" do
    assert Codec.decode_timeline_item(<<1, 2, 3>>) == :error
  end

  test "a screenshot, as libpebble2 reads it" do
    assert Codec.decode(0x1F40, <<0>>) == :screenshot_request

    assert Codec.encode({:screenshot, {200, 228}, "pixels"}) ==
             {0x1F40, <<0, 0, 0, 0, 2, 0, 0, 0, 200, 0, 0, 0, 228, "pixels">>}

    assert {0x1F40, <<3, _::binary-size(12)>>} = Codec.encode({:screenshot_error, :busy})

    pixels = :binary.copy(<<1, 2, 3, 4>>, 11_400)
    chunks = SandOS.Phone.Screenshot.chunks(pixels)
    assert length(chunks) == 46
    assert IO.iodata_to_binary(chunks) == pixels
  end

  test "reset commands, as libpebble2 numbers them" do
    assert Codec.decode(0x07D3, <<0x00>>) == {:reset, :reset}
    assert Codec.decode(0x07D3, <<0xFF>>) == {:reset, :prf}
    assert Codec.decode(0x07D3, <<0xFE>>) == {:reset, :factory_reset}
  end
end
