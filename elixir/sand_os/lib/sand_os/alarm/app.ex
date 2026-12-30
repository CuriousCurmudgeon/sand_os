defmodule SandOS.Alarm.App do
  @moduledoc """
  The alarms: a list, and a way to add one. Selecting one shows what can be
  changed. In setting a time, up and down held go on by themselves.
  """
  use SandOS.App, name: "Alarms"

  alias SandOS.UI
  alias SandOS.UI.Color
  alias SandOS.UI.Menu

  @hold_ms 400
  @repeat_ms 90
  @days [:once, :daily, :weekdays, :weekends]

  # :view is :list, {:alarm, alarm} or
  # {:time, alarm, :hour | :minute}, where a new alarm has id nil.
  def init(_), do: {:ok, list(0)}

  defp list(selected), do: %{view: :list, alarms: SandOS.Alarm.list(), selected: selected, repeat: nil}

  def handle_back(%{view: :list}), do: :close
  def handle_back(%{view: {:time, a, :minute}} = s), do: {:ok, %{stop(s) | view: {:time, a, :hour}}}
  def handle_back(%{view: {:time, {id, _, _, _}, :hour}} = s) when id != nil, do: {:ok, alarm(stop(s), id)}
  def handle_back(s), do: {:ok, list(0) |> Map.put(:repeat, stop(s).repeat)}

  def handle_input({:button, dir, :pressed}, %{view: {:time, _, _}} = s) when dir in [:up, :down] do
    s = stop(s)
    {:ok, %{step(s, dir) | repeat: :erlang.send_after(@hold_ms, self(), {:repeat, dir})}}
  end

  def handle_input({:button, dir, :released}, %{view: {:time, _, _}} = s) when dir in [:up, :down], do: {:ok, stop(s)}

  def handle_input({:button, dir, :pressed}, s) when dir in [:up, :down],
    do: {:ok, %{s | selected: Menu.move(menu(s), dir, nil).selected}}

  def handle_input({:button, :select, :pressed}, s), do: {:ok, select(s)}
  # A finger moving up turns the number up.
  def handle_input({:scroll, dir}, %{view: {:time, _, _}} = s),
    do: {:ok, step(stop(s), if(dir == :up, do: :down, else: :up))}

  def handle_input({:tap, _, _}, %{view: {:time, _, _}} = s), do: {:ok, select(s)}
  def handle_input({:scroll, dir}, s), do: {:ok, %{s | selected: Menu.scroll(menu(s), dir).selected}}

  def handle_input({:tap, _x, y}, s) do
    case Menu.tap(menu(s), y, SandOS.Display.size()) do
      nil -> {:ok, s}
      menu -> handle_input({:button, :select, :pressed}, %{s | selected: menu.selected})
    end
  end

  def handle_input(_, s), do: {:ok, s}

  def handle_info({:repeat, dir}, %{view: {:time, _, _}, repeat: timer} = s) when timer != nil,
    do: {:ok, %{step(s, dir) | repeat: :erlang.send_after(@repeat_ms, self(), {:repeat, dir})}}

  def handle_info(_, s), do: {:ok, s}

  defp stop(%{repeat: nil} = s), do: s

  defp stop(s) do
    :erlang.cancel_timer(s.repeat)
    %{s | repeat: nil}
  end

  defp step(%{view: {:time, {id, time, days, on}, part}} = s, dir),
    do: %{s | view: {:time, {id, change(time, part, if(dir == :up, do: 1, else: -1)), days, on}, part}}

  @doc "One up or down, around at the ends."
  def change({h, m}, :hour, by), do: {rem(h + by + 24, 24), m}
  def change({h, m}, :minute, by), do: {h, rem(m + by + 60, 60)}

  defp select(%{view: :list} = s) do
    case Enum.at(s.alarms, s.selected) do
      nil when length(s.alarms) >= 10 -> s
      nil -> %{s | view: {:time, {nil, {7, 0}, :once, true}, :hour}}
      {id, _, _, _} -> alarm(s, id)
    end
  end

  defp select(%{view: {:time, a, :hour}} = s), do: %{stop(s) | view: {:time, a, :minute}}

  defp select(%{view: {:time, {id, time, days, _}, :minute}} = s) do
    s = stop(s)
    # A time that was set is meant to ring.
    SandOS.Alarm.save(id, time, days, true)
    new = Enum.filter(SandOS.Alarm.list(), fn {i, t, d, _} -> i == id or (id == nil and {t, d} == {time, days}) end)

    # Then on what days: the new alarm's own menu.
    case new do
      [] -> list(0)
      found -> alarm(s, Enum.reduce(found, 0, fn a, top -> max(elem(a, 0), top) end))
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
        %{s | view: {:time, {id, time, days, on}, :hour}}

      3 ->
        SandOS.Alarm.delete(id)
        list(0)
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

  def render(%{view: {:time, {_, {h, m}, _, _}, part}}), do: draw_time(h, m, part, SandOS.Display.size())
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

  defp draw_time(h, m, part, {w, height}) do
    half = div(w, 2)

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 30, Color.vivid_cerulean()},
      {:text, 0, 1, w, if(part == :hour, do: "Hour", else: "Minutes"), :gothic_24_bold, Color.white(), :center}
    ] ++
      number(UI.two_digits(h), 8, half - 16, part == :hour) ++
      number(UI.two_digits(m), half + 8, half - 16, part == :minute) ++
      [
        {:text, 0, 74, w, ":", :leco_60_numbers_am_pm, Color.black(), :center},
        {:text, 0, height - 34, w, "Select: " <> if(part == :hour, do: "minutes", else: "done"), :gothic_18,
         Color.dark_gray(), :center}
      ]
  end

  defp number(text, x, w, chosen?) do
    {bg, fg} = if chosen?, do: {Color.vivid_cerulean(), Color.white()}, else: {Color.white(), Color.black()}
    [{:rect, x, 66, w, 86, bg}, {:text, x, 74, w, text, :leco_60_numbers_am_pm, fg, :center}]
  end
end
