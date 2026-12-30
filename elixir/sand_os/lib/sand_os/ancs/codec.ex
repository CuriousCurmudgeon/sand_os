defmodule SandOS.Ancs.Codec do
  @moduledoc """
  What an iPhone sends through the Apple Notification Center Service, decoded.
  Pure functions.
  """

  import Bitwise

  @categories {:other, :incoming_call, :missed_call, :voicemail, :social, :schedule, :email,
               :news, :health, :finance, :location, :entertainment}

  # Seconds from year 0 to 1970, as :calendar counts them.
  @epoch 62_167_219_200

  @type event :: %{
          event: :added | :modified | :removed,
          uid: binary(),
          silent: boolean(),
          pre_existing: boolean(),
          actions: [:positive | :negative],
          category: atom()
        }

  @doc "A notification added, modified or removed. The uid is only good for this connection."
  @spec decode_event(binary()) :: {:ok, event} | :error
  def decode_event(<<event, flags, category, _count, uid::binary-size(4)>>) when event <= 2 do
    {:ok,
     %{
       event: elem({:added, :modified, :removed}, event),
       uid: uid,
       silent: (flags &&& 1) != 0,
       # It was there before the watch connected.
       pre_existing: (flags &&& 4) != 0,
       # What the phone offers to do: answer, decline or clear.
       actions: for({bit, action} <- [{8, :positive}, {16, :negative}], (flags &&& bit) != 0, do: action),
       category: if(category < tuple_size(@categories), do: elem(@categories, category), else: :other)
     }}
  end

  def decode_event(_), do: :error

  @doc """
  The attributes of a notification: `:app_id`, `:title`, `:subtitle`, `:body`
  and `:date`, those that are not empty.
  """
  def decode_attributes(data), do: decode_attributes(data, %{})

  defp decode_attributes(<<id, len::16-little, value::binary-size(len), rest::binary>>, acc) do
    name = attribute(id)
    value = clean(value)
    decode_attributes(rest, if(name && value != "", do: Map.put(acc, name, value), else: acc))
  end

  defp decode_attributes(_, acc), do: acc

  defp attribute(0), do: :app_id
  defp attribute(1), do: :title
  defp attribute(2), do: :subtitle
  defp attribute(3), do: :body
  defp attribute(5), do: :date
  defp attribute(_), do: nil

  @doc "The name of an app, from its attributes. `nil` without one."
  def decode_app_name(<<0, len::16-little, value::binary-size(len), _::binary>>) when len > 0,
    do: clean(value)

  def decode_app_name(_), do: nil

  @doc """
  A date as iOS sends it (`"20261229T100936"`, the phone's local time) in UTC
  seconds since 1970, `nil` if it is not one: some iOS apps send others.
  """
  def decode_date(
        <<y::binary-size(4), mon::binary-size(2), d::binary-size(2), "T", h::binary-size(2),
          min::binary-size(2), s::binary-size(2), _::binary>>,
        utc_offset
      ) do
    case Enum.map([y, mon, d, h, min, s], &number/1) do
      [y, mon, d, h, min, s]
      when y >= 2000 and mon in 1..12 and d in 1..31 and h < 24 and min < 60 and s < 61 ->
        :calendar.datetime_to_gregorian_seconds({{y, mon, d}, {h, min, s}}) - @epoch - utc_offset

      _ ->
        nil
    end
  end

  def decode_date(_, _), do: nil

  # -1 if it is not a number.
  defp number(digits), do: number(digits, 0)
  defp number(<<c, rest::binary>>, n) when c in ?0..?9, do: number(rest, n * 10 + c - ?0)
  defp number("", n), do: n
  defp number(_, _), do: -1

  @doc """
  Text without what the watch cannot show: the invisible marks iOS puts
  around names for writing direction, and a character cut in half at the end.
  """
  def clean(text), do: clean(text, [])

  # U+200E, U+200F; U+202A to U+202E; U+2066 to U+2069
  defp clean(<<0xE2, 0x80, c, rest::binary>>, acc) when c in 0x8E..0x8F or c in 0xAA..0xAE,
    do: clean(rest, acc)

  defp clean(<<0xE2, 0x81, c, rest::binary>>, acc) when c in 0xA6..0xA9, do: clean(rest, acc)

  defp clean(<<c, rest::binary>>, acc) when c >= 0xC0 do
    size = if c >= 0xF0, do: 3, else: if(c >= 0xE0, do: 2, else: 1)

    case rest do
      <<more::binary-size(size), rest::binary>> -> clean(rest, [<<c, more::binary>> | acc])
      _ -> clean("", acc)
    end
  end

  defp clean(<<c, rest::binary>>, acc), do: clean(rest, [c | acc])
  defp clean("", acc), do: acc |> Enum.reverse() |> :erlang.iolist_to_binary()
end
