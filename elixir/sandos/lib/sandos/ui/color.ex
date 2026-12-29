defmodule SandOS.UI.Color do
  @moduledoc """
  The 64 colours of the Pebble Time 2's display, as ARGB2222 bytes.
  `rgb/3` takes channels 0..3; a few Pebble colour names are provided.
  """

  import Bitwise

  def rgb(r, g, b) when r in 0..3 and g in 0..3 and b in 0..3,
    do: 0xC0 ||| r <<< 4 ||| g <<< 2 ||| b

  def black, do: rgb(0, 0, 0)
  def white, do: rgb(3, 3, 3)
  def light_gray, do: rgb(2, 2, 2)
  def dark_gray, do: rgb(1, 1, 1)
  def red, do: rgb(3, 0, 0)
  def orange, do: rgb(3, 2, 0)
  def yellow, do: rgb(3, 3, 0)
  def green, do: rgb(0, 3, 0)
  def islamic_green, do: rgb(0, 2, 0)
  def cyan, do: rgb(0, 3, 3)
  def vivid_cerulean, do: rgb(0, 2, 3)
  def blue, do: rgb(0, 0, 3)
  def oxford_blue, do: rgb(0, 0, 1)
  def purple, do: rgb(2, 0, 2)
  def magenta, do: rgb(3, 0, 3)
  def chrome_yellow, do: rgb(3, 2, 0)
end
