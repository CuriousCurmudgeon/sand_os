defmodule SandOS.Alarm.App do
  @moduledoc """
  The alarms: a list, and a way to add one. Selecting one shows what can be
  changed.
  """
  use SandOS.App, name: "Alarms", icon: :alarm

  alias SandOS.UI.Menu
  alias SandOS.UI.TimePicker

  @rings [:once, :daily, :weekdays, :weekends, :choose]
  @names ~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday)

  # :view is :list, {:alarm, alarm}, {:rings, alarm} for when it rings,
  # {:days, alarm} with its days as a list, or
  # {:time, alarm, picker}, where a new alarm has id nil.
  def init(_), do: {:ok, list(0)}

  defp list(selected), do: %{view: :list, alarms: SandOS.Alarm.list(), selected: selected}

  def handle_back(%{view: :list}), do: :close

  def handle_back(%{view: {:rings, {id, _, _, _}}} = s), do: {:ok, alarm(s, id)}

  def handle_back(%{view: {:days, {id, time, days, _}}} = s) do
    # Days that were chosen are meant to ring.
    SandOS.Alarm.save(id, time, SandOS.Alarm.days(days), true)
    {:ok, alarm(s, id)}
  end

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

  defp select(%{view: {:rings, {id, time, days, on}}, selected: selected} = s) do
    case Enum.at(@rings, selected) do
      :choose ->
        %{s | view: {:days, {id, time, chosen(days), on}}, selected: 0}

      days ->
        SandOS.Alarm.save(id, time, days, on)
        alarm(s, id)
    end
  end

  defp select(%{view: {:days, {id, time, days, on}}, selected: selected} = s) do
    day = selected + 1
    days = if day in days, do: List.delete(days, day), else: [day | days]
    %{s | view: {:days, {id, time, days, on}}}
  end

  defp select(%{view: {:alarm, {id, time, days, on}}, selected: selected} = s) do
    case selected do
      0 ->
        SandOS.Alarm.save(id, time, days, not on)
        %{alarm(s, id) | selected: 0}

      1 ->
        %{s | view: {:rings, {id, time, days, on}}, selected: ring(days)}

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

  @doc "The line of the choices that `days` are."
  def ring(days) when is_list(days), do: length(@rings) - 1
  def ring(days), do: Enum.find_index(@rings, fn d -> d == days end)

  @doc "The days to start from in choosing them."
  def chosen(days) when is_list(days), do: days
  def chosen(:once), do: []
  def chosen(:daily), do: [1, 2, 3, 4, 5, 6, 7]
  def chosen(:weekdays), do: [1, 2, 3, 4, 5]
  def chosen(:weekends), do: [6, 7]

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

  defp menu(%{view: {:rings, {_, _, days, _}}} = s) do
    items = for ring <- @rings, do: if(ring == :choose, do: choose_name(days), else: days_name(ring))
    %{title: "Rings", items: items, selected: s.selected}
  end

  defp menu(%{view: {:days, {_, _, days, _}}} = s) do
    items =
      for {name, i} <- Enum.with_index(@names),
          do: if((i + 1) in days, do: "+  ", else: "-  ") <> name

    %{title: "Rings on", items: items, selected: s.selected}
  end

  defp choose_name(days) when is_list(days), do: "Days: " <> days_name(days)
  defp choose_name(_), do: "Choose days"

  @doc false
  def days_name([day]), do: Enum.at(@names, day - 1)

  def days_name(days) when is_list(days) do
    if length(days) <= 3,
      do: Enum.reduce(days, "", fn day, text -> text <> :binary.part(Enum.at(@names, day - 1), 0, 2) <> " " end) |> trim(),
      else: Integer.to_string(length(days)) <> " days"
  end

  def days_name(:once), do: "Once"
  def days_name(:daily), do: "Every day"
  def days_name(:weekdays), do: "Weekdays"
  def days_name(:weekends), do: "Weekends"

  defp trim(text), do: :binary.part(text, 0, byte_size(text) - 1)

  defp clock({h, m}), do: SandOS.Time.clock_text({h, m, 0})
end
