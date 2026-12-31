defmodule SandOS.Storage do
  @moduledoc """
  Settings kept across reboots: any term under any key, on the flash
  filesystem. Keys and values are serialized with the external term
  format; a key takes at most 127 bytes serialized, a value 2046.

      SandOS.Storage.put({:clock, :format}, :h24)
      SandOS.Storage.get({:clock, :format}, :h12)

  Each write goes to flash; keep them for settings, not for logging.

  What is larger goes in a file of its own, with `save/2` and `load/2`. A new
  one takes the place of the old when it is complete.

  What cannot be read counts as not there: a service that crashed on it would
  do so on every start, and the watch with it.
  """

  @compile {:no_warn_undefined, :sandos_storage}

  def get(key, default \\ nil) do
    case :sandos_storage.get(:erlang.term_to_binary(key)) do
      {:ok, bin} -> decode(bin, default)
      _ -> default
    end
  end

  def put(key, value), do: :sandos_storage.put(:erlang.term_to_binary(key), :erlang.term_to_binary(value))

  def delete(key), do: :sandos_storage.delete(:erlang.term_to_binary(key))

  @doc "What was saved in the file `name`."
  def load(name, default) do
    with {:ok, bin} <- :sandos_storage.read_file(name),
         {1, data} <- decode(bin, nil) do
      data
    else
      _ -> default
    end
  end

  def save(name, data) do
    with {:error, errno} <- :sandos_storage.write_file(name, :erlang.term_to_binary({1, data})) do
      IO.puts("sandos: cannot write #{name} (#{errno})")
      {:error, errno}
    end
  end

  defp decode(bin, default) do
    :erlang.binary_to_term(bin)
  catch
    _, _ ->
      IO.puts("sandos: something in flash is damaged")
      default
  end

  def keys, do: for(k <- :sandos_storage.keys(), do: :erlang.binary_to_term(k))
end
