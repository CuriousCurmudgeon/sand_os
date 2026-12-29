defmodule SandOS.Phone.PutBytesTest do
  use ExUnit.Case, async: true
  alias SandOS.Phone.{Codec, PutBytes}
  alias SandOS.Phone.PutBytes.Crc

  # libpebble2's stm32_crc.crc32
  test "legacy CRC matches libpebble2" do
    assert Crc.compute("") == 0xFFFFFFFF
    assert Crc.compute("a") == 0x6F60065B
    assert Crc.compute("abcd") == 0xA62F1C36
    assert Crc.compute("abcde") == 0x16D2D84B
    assert Crc.compute("hello world!!") == 0xB8CA5ED6
    assert Crc.compute(:erlang.list_to_binary(Enum.to_list(0..255))) == 0xB7EC66F4
  end

  test "decoding an init for a file" do
    init = Base.decode16!("01000004D20600456C697869722E46616E63792E61766D00")
    assert Codec.decode(0xBEEF, init) == {:put_init, 1234, 6, {:filename, "Elixir.Fancy.avm"}}
  end

  test "a whole transfer" do
    data = :binary.copy("x", 3000)

    {{:put_response, :ack, cookie}, t} =
      PutBytes.step({:put_init, 3000, 6, {:filename, "Elixir.A.avm"}}, PutBytes.new())

    {{:put_response, :ack, ^cookie}, t} = PutBytes.step({:put_data, cookie, binary_part(data, 0, 2000)}, t)
    {{:put_response, :ack, ^cookie}, t} = PutBytes.step({:put_data, cookie, binary_part(data, 2000, 1000)}, t)
    {{:put_response, :ack, ^cookie}, t} = PutBytes.step({:put_commit, cookie, Crc.compute(data)}, t)

    assert {{:put_response, :ack, ^cookie}, nil, {:install, "Elixir.A.avm", ^data}} =
             PutBytes.step({:put_install, cookie}, t)
  end

  test "a bad CRC, a wrong cookie, a non-file object are refused" do
    {{_, :ack, c}, t} = PutBytes.step({:put_init, 4, 6, {:filename, "x.avm"}}, nil)
    {{_, :ack, ^c}, t} = PutBytes.step({:put_data, c, "abcd"}, t)
    assert {{:put_response, :nack, ^c}, nil} = PutBytes.step({:put_commit, c, 123}, t)
    assert {{:put_response, :nack, 99}, ^t} = PutBytes.step({:put_data, 99, "a"}, t)
    assert {{:put_response, :nack, 0}, nil} = PutBytes.step({:put_init, 10, 5, {:app_id, 1}}, nil)
  end
end
