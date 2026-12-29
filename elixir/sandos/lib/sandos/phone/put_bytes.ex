defmodule SandOS.Phone.PutBytes do
  @moduledoc """
  Receiving an object over Put Bytes: init, data chunks, commit (with the
  Pebble's STM32-style CRC), install. One transfer at a time. Pure: each
  step takes the transfer state and returns `{reply, new_state}` plus, on
  install, `{:install, filename, binary}`.

  Only files (object type 6) are taken: they are app packs (`*.avm`),
  installed by `SandOS.Installer`.
  """

  @file_type 6
  @max_size 256 * 1024

  def new, do: nil

  def step({:put_init, size, @file_type, {:filename, name}}, _state) when size <= @max_size do
    cookie = rem(:erlang.unique_integer([:positive]), 0xFFFFFFFE) + 1
    {{:put_response, :ack, cookie}, %{cookie: cookie, size: size, name: name, data: [], got: 0, crc_ok: false}}
  end

  def step({:put_init, _, _, _}, state), do: {{:put_response, :nack, 0}, state}

  def step({:put_data, cookie, data}, %{cookie: cookie} = t) do
    if t.got + byte_size(data) <= t.size do
      {{:put_response, :ack, cookie}, %{t | data: [t.data | data], got: t.got + byte_size(data)}}
    else
      {{:put_response, :nack, cookie}, nil}
    end
  end

  def step({:put_commit, cookie, crc}, %{cookie: cookie} = t) do
    data = :erlang.iolist_to_binary(t.data)

    if t.got == t.size and crc(data) == crc do
      {{:put_response, :ack, cookie}, %{t | data: data, crc_ok: true}}
    else
      {{:put_response, :nack, cookie}, nil}
    end
  end

  def step({:put_install, cookie}, %{cookie: cookie, crc_ok: true} = t),
    do: {{:put_response, :ack, cookie}, nil, {:install, t.name, t.data}}

  def step({:put_abort, cookie}, %{cookie: cookie}), do: {{:put_response, :ack, cookie}, nil}

  def step({_cmd, cookie, _}, state), do: {{:put_response, :nack, cookie}, state}
  def step({_cmd, cookie}, state), do: {{:put_response, :nack, cookie}, state}

  @doc """
  Pebble's legacy CRC32: the STM32 hardware CRC over little-endian words,
  a short last word zero-padded at the front and byte-reversed (as
  libpebble2's `stm32_crc` does). On the watch it is a NIF.
  """
  @compile {:no_warn_undefined, :sandos_sys}

  # NIF-only modules do not count as exported on AtomVM: try the NIF, fall
  # back to the reference implementation off the watch (host tests).
  def crc(data) do
    :sandos_sys.crc32_legacy(data)
  rescue
    UndefinedFunctionError -> SandOS.Phone.PutBytes.Crc.compute(data)
  end
end

defmodule SandOS.Phone.PutBytes.Crc do
  @moduledoc false
  # Reference implementation, for host tests.
  import Bitwise

  @poly 0x04C11DB7

  def compute(data), do: words(data, 0xFFFFFFFF)

  defp words(<<w::little-32, rest::binary>>, crc), do: words(rest, word(w, crc))
  defp words(<<>>, crc), do: crc

  defp words(tail, crc) do
    # Short last word: zero-padded in front, then reversed.
    padded = :binary.copy(<<0>>, 4 - byte_size(tail)) <> tail
    <<w::big-32>> = padded
    word(w, crc)
  end

  defp word(w, crc), do: bits(bxor(crc, w), 32)

  defp bits(crc, 0), do: crc

  defp bits(crc, n) do
    crc = if (crc &&& 0x80000000) != 0, do: bxor(crc <<< 1, @poly), else: crc <<< 1
    bits(crc &&& 0xFFFFFFFF, n - 1)
  end
end
