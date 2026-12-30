defmodule SandOS.Bluetooth.Pairing do
  @moduledoc """
  Asks whether to pair with a phone: Up accepts, Down or Back refuses. The
  code must be the one the phone shows. Closes by itself a moment after the
  pairing ends.
  """
  use SandOS.App, name: "Pair phone", popup: 2

  alias SandOS.UI.Color

  @shown_ms 3000

  def init(_), do: {:ok, note(%{pairing: nil, closing: false}, SandOS.Bluetooth.subscribe())}

  def handle_info({:sandos_bluetooth, info}, s), do: {:ok, note(s, info)}
  # Not if another phone asks meanwhile.
  def handle_info(:close, %{closing: true} = s), do: {:close, s}
  def handle_info(_, s), do: {:ok, s}

  def handle_input({:button, :up, :pressed}, s), do: answer(s, true)
  def handle_input({:button, :down, :pressed}, s), do: answer(s, false)
  def handle_input(_, s), do: {:ok, s}

  def handle_back(s) do
    answer(s, false)
    :close
  end

  defp answer(%{pairing: {:confirm, _, _}} = s, accept) do
    SandOS.Bluetooth.answer(accept)
    {:ok, s}
  end

  defp answer(s, _), do: {:ok, s}

  defp note(s, %{pairing: pairing}) do
    over = pairing in [:paired, :not_paired]
    if over and not s.closing, do: :erlang.send_after(@shown_ms, self(), :close)
    %{s | pairing: pairing, closing: over}
  end

  def render(s), do: draw(s.pairing, SandOS.Display.size())

  @doc "The screen for a state of the pairing (`t:SandOS.Bluetooth.info/0`)."
  def draw({:confirm, name, code}, {w, h}) do
    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.vivid_cerulean()},
      {:text, 0, 2, w, "Pair phone?", :gothic_24_bold, Color.white(), :center},
      {:text, 0, 40, w, name || "Unknown phone", :gothic_24, Color.black(), :center},
      {:text, 0, 72, w, spaced(code), :leco_42_numbers, Color.black(), :center},
      {:text, 0, 124, w, "Same code on phone?", :gothic_18, Color.dark_gray(), :center},
      {:text, 0, h - 72, w - 8, "Up: pair", :gothic_24_bold, Color.islamic_green(), :right},
      {:text, 0, h - 40, w - 8, "Down: refuse", :gothic_24_bold, Color.red(), :right}
    ]
  end

  def draw(:waiting, size), do: message("Confirm on the phone", Color.vivid_cerulean(), size)
  def draw(:paired, size), do: message("Paired", Color.islamic_green(), size)
  def draw(_, size), do: message("Not paired", Color.dark_gray(), size)

  defp message(text, color, {w, h}) do
    [
      {:fill, color},
      {:text, 0, div(h, 2) - 18, w, text, :gothic_24_bold, Color.white(), :center}
    ]
  end

  @doc "A code as phones show it: `\"123456\"` -> `\"123 456\"`."
  def spaced(<<a::binary-size(3), b::binary-size(3)>>), do: a <> " " <> b
  def spaced(code), do: code
end
