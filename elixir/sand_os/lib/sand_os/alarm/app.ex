defmodule SandOS.Alarm.App do
  @moduledoc """
  The alarms: a list, and a way to add one. Selecting one shows what can be
  changed.
  """
  use SandOS.App, name: "Alarms"

  alias SandOS.UI.Menu
  alias SandOS.UI.TimePicker

  @days [:once, :daily, :weekdays, :weekends]

  # :view is :list, {:alarm, alarm} or
  # {:time, alarm, picker}, where a new alarm has id nil.
  def init(_), do: {:ok, list(0)}

  defp list(selected), do: %{view: :list, alarms: SandOS.Alarm.list(), selected: selected}

  def handle_back(%{view: :list}), do: :close

  def handle_back(%{view: {:time, {id, _, _, _} = a, picker}} = s) do
    case TimePicker.back(picker) do
      {:ok, picker} -> {:ok, %{s | view: {:time, a, picker}}}
      :close when id != nil -> {:ok, alarm(s, id)}
      :close -> {:ok, list(0)}
    end
  end

  def handle_back(_), do: {:ok, list(0)}

  def handle_input(event, %{view: {:time, a, picker}} = s) do
    case TimePicker.input(picker, event) do
      {:ok, picker} -> {:ok, %{s | view: {:time, a, picker}}}
      {:done, time} -> {:ok, set_time(s, a, time)}
    end
  end

  def handle_input({:button, dir, :pressed}, s) when dir in [:up, :down],
    do: {:ok, %{s | selected: Menu.move(menu(s), dir, nil).selected}}

  def handle_input({:button, :select, :pressed}, s), do: {:ok, select(s)}
  def handle_input({:scroll, dir}, s), do: {:ok, %{s | selected: Menu.scroll(menu(s), dir).selected}}

  def handle_input({:tap, _x, y}, s) do
    case Menu.tap(menu(s), y, SandOS.Display.size()) do
      nil -> {:ok, s}
      menu -> handle_input({:button, :select, :pressed}, %{s | selected: menu.selected})
    end
  end

  def handle_input(_, s), do: {:ok, s}

  def handle_info({:time_picker, _} = message, %{view: {:time, a, picker}} = s),
    do: {:ok, %{s | view: {:time, a, TimePicker.info(picker, message)}}}

  def handle_info(_, s), do: {:ok, s}

  defp select(%{view: :list} = s) do
    case Enum.at(s.alarms, s.selected) do
      nil when length(s.alarms) >= 10 -> s
      nil -> %{s | view: {:time, {nil, {7, 0}, :once, true}, TimePicker.new({7, 0})}}
      {id, _, _, _} -> alarm(s, id)
    end
  end

  defp select(%{view: {:alarm, {id, time, days, on}}, selected: selected} = s) do
    case selected do
      0 ->
        SandOS.Alarm.save(id, time, days, not on)
        %{alarm(s, id) | selected: 0}

      1 ->
        SandOS.Alarm.save(id, time, next(days), on)
        %{alarm(s, id) | selected: 1}

      2 ->
        %{s | view: {:time, {id, time, days, on}, TimePicker.new(time)}}

      3 ->
        SandOS.Alarm.delete(id)
        list(0)
    end
  end

  defp set_time(s, {id, _, days, _}, time) do
    # A time that was set is meant to ring.
    SandOS.Alarm.save(id, time, days, true)
    new = Enum.filter(SandOS.Alarm.list(), fn {i, t, d, _} -> i == id or (id == nil and {t, d} == {time, days}) end)

    # Then on what days: the new alarm's own menu.
    case new do
      [] -> list(0)
      found -> alarm(s, Enum.reduce(found, 0, fn a, top -> max(elem(a, 0), top) end))
    end
  end

  defp alarm(s, id) do
    case Enum.find(SandOS.Alarm.list(), fn a -> elem(a, 0) == id end) do
      nil -> list(0)
      found -> %{s | view: {:alarm, found}, selected: 1}
    end
  end

  defp next(days) do
    index = Enum.find_index(@days, fn d -> d == days end)
    Enum.at(@days, rem(index + 1, length(@days)))
  end

  def render(%{view: {:time, _, picker}}), do: TimePicker.render(picker, SandOS.Display.size())
  def render(s), do: Menu.render(menu(s), SandOS.Display.size())

  defp menu(%{view: :list} = s) do
    items =
      for {_, time, days, on} <- s.alarms,
          do: clock(time) <> "  " <> if(on, do: days_name(days), else: "Off")

    new = if length(items) < 10, do: ["Add an alarm"], else: []
    %{title: "Alarms", items: items ++ new, selected: s.selected}
  end

  defp menu(%{view: {:alarm, {_, time, days, on}}} = s) do
    items = [if(on, do: "Turn off", else: "Turn on"), "Rings: " <> days_name(days), "Change time", "Delete"]
    %{title: clock(time) <> if(on, do: "", else: "  Off"), items: items, selected: s.selected}
  end

  defp days_name(:once), do: "Once"
  defp days_name(:daily), do: "Every day"
  defp days_name(:weekdays), do: "Weekdays"
  defp days_name(:weekends), do: "Weekends"

  defp clock({h, m}), do: SandOS.Time.clock_text({h, m, 0})
end
