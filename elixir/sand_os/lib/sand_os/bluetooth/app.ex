defmodule SandOS.Bluetooth.App do
  @moduledoc """
  Bluetooth settings: the watch's name, and its phone. While this is open a
  new phone can pair, which closes it. Select, twice, forgets the paired phone.
  """
  use SandOS.App, name: "Bluetooth"

  alias SandOS.UI.Color

  def init(_) do
    info = SandOS.Bluetooth.subscribe()
    :ok = SandOS.Bluetooth.allow_pairing()
    {:ok, %{info: info, sure: false}}
  end

  # One phone at a time: open under the pairing, it would let in the next, and
  # the phone just replaced asks at once.
  def handle_info({:sandos_bluetooth, %{pairing: :paired}}, %{info: %{pairing: before}} = s) when before != :paired,
    do: {:close, s}

  def handle_info({:sandos_bluetooth, info}, s), do: {:ok, %{s | info: info, sure: s.sure and info.paired}}
  def handle_info(_, s), do: {:ok, s}

  def handle_input({:button, :select, :pressed}, %{info: %{paired: true}, sure: false} = s),
    do: {:ok, %{s | sure: true}}

  def handle_input({:button, :select, :pressed}, %{info: %{paired: true}} = s) do
    SandOS.Bluetooth.forget()
    {:ok, %{s | sure: false}}
  end

  def handle_input({:button, _, :pressed}, s), do: {:ok, %{s | sure: false}}
  def handle_input(_, s), do: {:ok, s}

  def render(s), do: draw(s.info, s.sure, SandOS.Display.size())

  def draw(info, sure, {w, h}) do
    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.vivid_cerulean()},
      {:text, 0, 2, w, "Bluetooth", :gothic_24_bold, Color.white(), :center}
    ] ++ body(info, sure, w, h)
  end

  defp body(%{state: :up} = info, sure, w, h) do
    [
      {:text, 0, 46, w, info.name, :gothic_28_bold, Color.black(), :center},
      {:text, 0, 80, w, SandOS.Bluetooth.format_address(info.address), :gothic_18, Color.dark_gray(), :center},
      {:text, 0, 116, w, phone(info), :gothic_24, Color.black(), :center},
      {:text, 0, h - 44, w, hint(info, sure), :gothic_18_bold, if(sure, do: Color.red(), else: Color.dark_gray()),
       :center}
    ]
  end

  defp body(%{state: :starting}, _, w, _), do: [{:text, 0, 90, w, "Starting", :gothic_24, Color.black(), :center}]
  defp body(_, _, w, _), do: [{:text, 0, 90, w, "Did not start", :gothic_24, Color.red(), :center}]

  defp phone(%{connected: true}), do: "Phone connected"
  defp phone(%{paired: true}), do: "Phone not here"
  defp phone(_), do: "No phone paired"

  defp hint(%{paired: true}, true), do: "Select again to forget it"
  defp hint(%{paired: true}, _), do: "Select: forget phone"
  defp hint(_, _), do: "Pair from the phone app"
end
