defmodule SandOS.Notify.App do
  @moduledoc """
  The notifications: a list of who sent what; select opens one, select
  again dismisses it, back returns to the list.
  """
  use SandOS.App, name: "Notifications"

  alias SandOS.UI.Menu
  alias SandOS.UI.Color

  def init(_), do: {:ok, list_state(0)}

  defp list_state(selected) do
    items = SandOS.Notify.list()

    labels =
      for i <- items do
        {title, _, _} = SandOS.Notify.summary(i)
        title
      end

    %{view: :list, items: items, menu: %{title: "Notifications", items: labels, selected: selected}, scroll: 0}
  end

  def handle_input({:button, dir, :pressed}, %{view: :list} = s) when dir in [:up, :down],
    do: {:ok, %{s | menu: Menu.move(s.menu, dir, nil)}}

  def handle_input({:button, :select, :pressed}, %{view: :list, items: [_ | _]} = s),
    do: {:ok, %{s | view: :detail, scroll: 0}}

  def handle_input({:button, :down, :pressed}, %{view: :detail} = s), do: {:ok, %{s | scroll: s.scroll + 1}}

  def handle_input({:button, :up, :pressed}, %{view: :detail} = s),
    do: {:ok, %{s | scroll: max(0, s.scroll - 1)}}

  def handle_input({:button, :select, :pressed}, %{view: :detail} = s) do
    item = Enum.at(s.items, s.menu.selected)
    SandOS.Notify.delete(item.id)
    {:ok, list_state(max(0, s.menu.selected - 1))}
  end

  def handle_input(_, s), do: {:ok, s}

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
