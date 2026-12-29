defmodule SandOS.Phone.AppMessage do
  @moduledoc """
  AppMessage (endpoint 48): dictionaries between a watch app and its phone
  side (PebbleKit JS), addressed by the app's UUID. Keys are integers; the
  Pebble SDK numbers an app's `messageKeys` from 10000 in order.

  Values decode to binaries (strings without their NUL; byte arrays as
  `{:bytes, binary}`) and integers. On encoding, a binary is a string and an
  integer is an int32.
  """

  import Bitwise

  @endpoint 0x0030
  @push 0x01
  @ack 0xFF
  @nack 0x7F

  def endpoint, do: @endpoint

  def decode(<<@push, txid, uuid::binary-size(16), count, tuples::binary>>) do
    case tuples(tuples, count, %{}) do
      {:ok, dict} -> {:push, txid, uuid, dict}
      :error -> {:invalid, txid}
    end
  end

  def decode(<<@ack, txid, _::binary>>), do: {:ack, txid}
  def decode(<<@nack, txid, _::binary>>), do: {:nack, txid}
  def decode(_), do: :invalid

  def encode_push(txid, uuid, dict) do
    tuples = for {k, v} <- dict, into: <<>>, do: tuple(k, v)
    <<@push, txid &&& 0xFF, uuid::binary-size(16), map_size(dict), tuples::binary>>
  end

  def encode_ack(txid), do: <<@ack, txid>>
  def encode_nack(txid), do: <<@nack, txid>>

  defp tuples(<<>>, 0, dict), do: {:ok, dict}

  defp tuples(<<key::little-32, type, len::little-16, value::binary-size(len), rest::binary>>, n, dict)
       when n > 0 do
    case value(type, value) do
      {:ok, v} -> tuples(rest, n - 1, Map.put(dict, key, v))
      :error -> :error
    end
  end

  defp tuples(_, _, _), do: :error

  defp value(0, b), do: {:ok, {:bytes, b}}
  defp value(1, b), do: {:ok, cstring(b)}
  defp value(2, <<v>>), do: {:ok, v}
  defp value(2, <<v::little-16>>), do: {:ok, v}
  defp value(2, <<v::little-32>>), do: {:ok, v}
  defp value(3, <<v::signed>>), do: {:ok, v}
  defp value(3, <<v::little-signed-16>>), do: {:ok, v}
  defp value(3, <<v::little-signed-32>>), do: {:ok, v}
  defp value(_, _), do: :error

  defp cstring(b) do
    case :binary.match(b, <<0>>) do
      {i, _} -> binary_part(b, 0, i)
      :nomatch -> b
    end
  end

  defp tuple(k, {:bytes, b}), do: <<k::little-32, 0, byte_size(b)::little-16, b::binary>>
  defp tuple(k, s) when is_binary(s), do: <<k::little-32, 1, byte_size(s) + 1::little-16, s::binary, 0>>
  defp tuple(k, i) when is_integer(i), do: <<k::little-32, 3, 4::little-16, i::little-signed-32>>

  @doc "A UUID as text (8-4-4-4-12 hex) to its 16 bytes."
  def uuid(text) do
    hex = text |> String.replace("-", "")
    for <<h::binary-size(2) <- hex>>, into: <<>>, do: <<String.to_integer(h, 16)>>
  end
end
