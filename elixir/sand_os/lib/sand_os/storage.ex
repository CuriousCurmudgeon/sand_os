defmodule SandOS.Storage do
  @moduledoc """
  Settings kept across reboots: any term under any key, on the flash
  filesystem. Keys and values are serialized with the external term
  format; a key takes at most 127 bytes serialized, a value 2046.

      SandOS.Storage.put({:clock, :format}, :h24)
      SandOS.Storage.get({:clock, :format}, :h12)

  Each write goes to flash; keep them for settings, not for logging.
  """

  @compile {:no_warn_undefined, :sandos_storage}

  def get(key, default \\ nil) do
    case :sandos_storage.get(:erlang.term_to_binary(key)) do
      {:ok, bin} -> :erlang.binary_to_term(bin)
      _ -> default
    end
  end

  def put(key, value), do: :sandos_storage.put(:erlang.term_to_binary(key), :erlang.term_to_binary(value))

  def delete(key), do: :sandos_storage.delete(:erlang.term_to_binary(key))

  def keys, do: for(k <- :sandos_storage.keys(), do: :erlang.binary_to_term(k))
end
