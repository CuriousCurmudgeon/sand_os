defmodule SandOS.QuietTime.App do
  @moduledoc """
  Quiet time now, daily, and its hours. Select changes a line: the first two
  between on and off, a time as an alarm's. Setting one turns the daily hours on.
  """
  use SandOS.App, name: "Quiet time", icon: :moon

  alias SandOS.QuietTime
  alias SandOS.UI.Menu
  alias SandOS.UI.TimePicker

  # :editing is nil or {:from | :to, picker}.
  def init(_), do: {:ok, %{set: QuietTime.get(), selected: 0, editing: nil}}

  def handle_input(event, %{editing: {key, picker}} = s) do
    case TimePicker.input(picker, event) do
      {:ok, picker} -> {:ok, %{s | editing: {key, picker}}}
      {:done, time} -> {:ok, keep(%{s | set: QuietTime.set_time(s.set, key, time)})}
    end
  end

  def handle_input({:button, dir, :pressed}, s) when dir in [:up, :down],
    do: {:ok, %{s | selected: Menu.move(menu(s), dir, nil).selected}}

  def handle_input({:button, :select, :pressed}, s) do
    case s.selected do
      0 ->
        QuietTime.toggle()
        {:ok, %{s | set: QuietTime.get()}}

      1 ->
        # What was set by hand for the hours before no longer counts.
        {:ok, keep(%{s | set: %{s.set | daily: not s.set.daily, by_hand: nil}})}

      2 ->
        {:ok, %{s | editing: {:from, TimePicker.new(s.set.from, "From")}}}

      3 ->
        {:ok, %{s | editing: {:to, TimePicker.new(s.set.to, "To")}}}
    end
  end

  def handle_input({:scroll, dir}, s), do: {:ok, %{s | selected: Menu.scroll(menu(s), dir).selected}}

  def handle_input({:tap, _x, y}, s) do
    case Menu.tap(menu(s), y, SandOS.Display.size()) do
      nil -> {:ok, s}
      menu -> handle_input({:button, :select, :pressed}, %{s | selected: menu.selected})
    end
  end

  def handle_input(_, s), do: {:ok, s}

  def handle_back(%{editing: nil}), do: :close

  def handle_back(%{editing: {key, picker}} = s) do
    case TimePicker.back(picker) do
      {:ok, picker} -> {:ok, %{s | editing: {key, picker}}}
      :close -> {:ok, %{s | editing: nil}}
    end
  end

  def handle_info({:time_picker, _} = message, %{editing: {key, picker}} = s),
    do: {:ok, %{s | editing: {key, TimePicker.info(picker, message)}}}

  def handle_info(_, s), do: {:ok, s}

  defp keep(s) do
    :ok = QuietTime.put(s.set)
    %{s | editing: nil}
  end

  def render(%{editing: {_, picker}}), do: TimePicker.render(picker, SandOS.Display.size())
  def render(s), do: Menu.render(menu(s), SandOS.Display.size())

  defp menu(s), do: menu(s, QuietTime.on?(s.set, SandOS.Time.now()))

  @doc "The lines, with quiet time `on?` now."
  def menu(s, on?) do
    items = [
      "Now: " <> on_off(on?),
      "Daily: " <> on_off(s.set.daily),
      "From " <> time(s.set.from),
      "To " <> time(s.set.to)
    ]

    %{title: "Quiet time", items: items, selected: s.selected}
  end

  defp on_off(true), do: "on"
  defp on_off(false), do: "off"

  defp time({h, m}), do: SandOS.Time.clock_text({h, m, 0})
end
