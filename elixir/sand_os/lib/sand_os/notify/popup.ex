defmodule SandOS.Notify.Popup do
  @moduledoc "Shows the newest notification. Down scrolls; back closes."
  use SandOS.App, name: "Notification"

  def init(_) do
    case SandOS.Notify.list() do
      [item | _] -> {:ok, %{item: item, scroll: 0}}
      [] -> {:ok, %{item: nil, scroll: 0}}
    end
  end

  def handle_input({:button, :down, :pressed}, s), do: {:ok, %{s | scroll: s.scroll + 1}}
  def handle_input({:button, :up, :pressed}, s), do: {:ok, %{s | scroll: max(0, s.scroll - 1)}}
  def handle_input(_, s), do: {:ok, s}

  def render(%{item: nil}), do: [{:fill, SandOS.UI.Color.white()}]
  def render(s), do: SandOS.Notify.View.render(s.item, s.scroll, SandOS.Display.size())
end
