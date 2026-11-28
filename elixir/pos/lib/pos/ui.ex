defmodule Pos.UI do
  @moduledoc "Small helpers for building canvas commands."

  @doc "0..99 as two digits: 7 -> \"07\"."
  def two_digits(n) when n < 10, do: "0" <> Integer.to_string(n)
  def two_digits(n), do: Integer.to_string(n)
end
