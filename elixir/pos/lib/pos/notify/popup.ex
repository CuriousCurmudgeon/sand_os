defmodule Pos.Notify.Popup do
  @moduledoc "Shows the newest notification. Down scrolls; back closes."
  use Pos.App, name: "Notification"

  def init(_) do
    case Pos.Notify.list() do
      [item | _] -> {:ok, %{item: item, scroll: 0}}
      [] -> {:ok, %{item: nil, scroll: 0}}
    end
  end

  def handle_input({:button, :down, :pressed}, s), do: {:ok, %{s | scroll: s.scroll + 1}}
  def handle_input({:button, :up, :pressed}, s), do: {:ok, %{s | scroll: max(0, s.scroll - 1)}}
  def handle_input(_, s), do: {:ok, s}

  def render(%{item: nil}), do: [{:fill, Pos.UI.Color.white()}]
  def render(s), do: Pos.Notify.View.render(s.item, s.scroll, Pos.Display.size())
end
