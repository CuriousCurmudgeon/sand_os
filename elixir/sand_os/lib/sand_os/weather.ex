defmodule SandOS.Weather do
  @moduledoc """
  The weather, as the phone app sends it for each of its places
  (`SandOS.Phone`, BlobDB's weather database). `SandOS.Weather.App` shows it.

  No process of its own: the places are in `SandOS.Storage`. Temperatures are
  in the unit chosen on the phone. One that is not known is nil.

  The phone writes records of version 3 to a watch that does not report support
  for the longer ones of version 4, as we don't.
  """

  @key {:sand_os, :weather}
  @max 10
  @unknown 0x7FFF

  @doc "All places: where the phone is first, then by name."
  def places, do: for({_key, place} <- stored(), do: place)

  @doc "Adds what the phone sent for the place `key`, or changes it."
  def insert(key, record) do
    with {:ok, place} <- decode(record) do
      stored = put(stored(), key, place)
      if length(stored) > @max, do: {:error, :full}, else: SandOS.Storage.put(@key, stored)
    end
  end

  def delete(key), do: SandOS.Storage.put(@key, List.keydelete(stored(), key, 0))
  def clear, do: SandOS.Storage.delete(@key)

  defp stored, do: SandOS.Storage.get(@key, [])

  # Pure

  def put(stored, key, place),
    do: Enum.sort_by([{key, place} | List.keydelete(stored, key, 0)], fn {_, p} -> {not p.here?, p.name} end)

  def decode(
        <<3, now::little-signed-16, type, high::little-signed-16, low::little-signed-16, type2,
          high2::little-signed-16, low2::little-signed-16, updated::little-32, here, _size::little-16,
          n::little-16, name::binary-size(n), rest::binary>>
      ) do
    {:ok,
     %{
       name: short(name, 60),
       here?: here != 0,
       updated: updated,
       now: known(now),
       says: phrase(rest, type),
       type: type,
       today: {known(high), known(low)},
       tomorrow: {type2, known(high2), known(low2)}
     }}
  end

  def decode(_), do: :error

  defp known(@unknown), do: nil
  defp known(temperature), do: temperature

  # The phone's own words for it, in its language.
  defp phrase(<<n::little-16, text::binary-size(n), _::binary>>, _type) when n > 0, do: short(text, 60)
  defp phrase(_, type), do: words(type)

  # Not in the middle of a character. All of them have to fit in one value.
  defp short(text, max) when byte_size(text) <= max, do: text

  defp short(text, max) do
    case :binary.at(text, max) do
      c when c in 0x80..0xBF -> short(text, max - 1)
      _ -> :binary.part(text, 0, max)
    end
  end

  @doc "What the weather is, by the number the phone gives it."
  def words(0), do: "Partly cloudy"
  def words(1), do: "Cloudy"
  def words(2), do: "Light snow"
  def words(3), do: "Light rain"
  def words(4), do: "Rain"
  def words(5), do: "Snow"
  def words(7), do: "Sunny"
  def words(8), do: "Rain and snow"
  def words(_), do: ""

  @doc "Its picture, of `SandOS.UI.Icon`'s."
  def icon(0), do: :sun_cloud
  def icon(type) when type in [2, 5, 8], do: :snow
  def icon(type) when type in [3, 4], do: :rain
  def icon(7), do: :sun
  def icon(_), do: :cloud
end
