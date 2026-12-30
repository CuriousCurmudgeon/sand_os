defmodule SandOS.Notify.App do
  @moduledoc """
  The notifications: a list of who sent what; select opens one, select
  again dismisses it, back returns to the list. The last line clears all of
  them, on the watch only.
  """
  use SandOS.App, name: "Notifications"

  alias SandOS.Notify.View
  alias SandOS.UI.Menu
  alias SandOS.UI.Color

  def init(_), do: {:ok, list_state(0)}

  defp list_state(selected) do
    items = SandOS.Notify.list()
    {w, _} = SandOS.Display.size()
    {now, offset} = {:erlang.system_time(:second), SandOS.Time.utc_offset()}

    labels =
      for i <- items do
        {title, _, _} = SandOS.Notify.summary(i)
        time = View.time(i.timestamp, now, offset)
        {SandOS.UI.fit(title, :gothic_24_bold, w - 24 - SandOS.UI.text_width(time, :gothic_18)), time}
      end

    clear = if items == [], do: [], else: ["Clear all"]
    menu = %{title: "Notifications", items: labels ++ clear, selected: selected}
    %{view: :list, items: items, menu: menu, scroll: 0, sure: false}
  end

  def handle_input({:button, dir, :pressed}, %{view: :list} = s) when dir in [:up, :down],
    do: {:ok, %{s | menu: Menu.move(unsure(s).menu, dir, nil), sure: false}}

  def handle_input({:button, :select, :pressed}, %{view: :list, items: [_ | _]} = s) do
    cond do
      s.menu.selected < length(s.items) ->
        {:ok, %{s | view: :detail, scroll: 0}}

      s.sure ->
        SandOS.Notify.clear()
        {:ok, list_state(0)}

      true ->
        {:ok, %{s | menu: last(s.menu, "Select again: clear"), sure: true}}
    end
  end

  def handle_input({:button, dir, :pressed}, %{view: :detail} = s) when dir in [:up, :down],
    do: handle_input({:scroll, dir}, s)

  def handle_input({:scroll, dir}, %{view: :list} = s),
    do: {:ok, %{s | menu: Menu.scroll(unsure(s).menu, dir), sure: false}}

  def handle_input({:scroll, dir}, %{view: :detail} = s) do
    item = Enum.at(s.items, s.menu.selected)
    {:ok, %{s | scroll: SandOS.Notify.View.scroll(item, s.scroll, dir, SandOS.Display.size())}}
  end

  def handle_input({:tap, _x, y}, %{view: :list, items: [_ | _]} = s) do
    case Menu.tap(s.menu, y, SandOS.Display.size()) do
      nil -> {:ok, s}
      # Of the line that clears all, only a second tap on it is sure.
      %{selected: i} = menu when i == s.menu.selected -> handle_input({:button, :select, :pressed}, %{s | menu: menu})
      menu -> handle_input({:button, :select, :pressed}, %{s | menu: unsure(%{s | menu: menu}).menu, sure: false})
    end
  end

  def handle_input({:button, :select, :pressed}, %{view: :detail} = s) do
    item = Enum.at(s.items, s.menu.selected)
    SandOS.Notify.dismiss(item)
    {:ok, list_state(max(0, s.menu.selected - 1))}
  end

  def handle_input(_, s), do: {:ok, s}

  defp unsure(%{sure: false} = s), do: s
  defp unsure(s), do: %{s | menu: last(s.menu, "Clear all")}

  defp last(menu, label), do: %{menu | items: Enum.slice(menu.items, 0, length(menu.items) - 1) ++ [label]}

  def render(%{view: :list, items: []}) do
    {w, _} = SandOS.Display.size()

    [
      {:fill, Color.white()},
      {:text, 0, 90, w, "No notifications", :gothic_24_bold, Color.dark_gray(), :center}
    ]
  end

  def render(%{view: :list} = s), do: Menu.render(s.menu, SandOS.Display.size())

  def render(%{view: :detail} = s),
    do: SandOS.Notify.View.render(Enum.at(s.items, s.menu.selected), s.scroll, SandOS.Display.size())
end
