defmodule SandOS.Notify.Popup do
  @moduledoc """
  Shows the newest notification. Down scrolls; back closes, and so does
  clearing the notification on the phone. Select is done with it: it is
  cleared, on an iPhone too. Left alone it closes after 3 minutes, as stock's.
  """
  use SandOS.App, name: "Notification", popup: 1

  @close_after_ms 180_000

  def init(_) do
    :ok = SandOS.Notify.subscribe()
    SandOS.Notify.Log.add("popup opens")
    :erlang.send_after(@close_after_ms, self(), :close)

    case SandOS.Notify.list() do
      [item | _] -> {:ok, %{item: item, scroll: 0}}
      [] -> {:ok, %{item: nil, scroll: 0}}
    end
  end

  def handle_info({:sandos_notify, :removed, id}, %{item: %{id: id}} = s), do: close(s, "removed")
  def handle_info({:sandos_notify, :changed, id, item}, %{item: %{id: id}} = s), do: {:ok, %{s | item: item}}
  def handle_info(:close, s), do: close(s, "after 3 min")
  def handle_info(_, s), do: {:ok, s}

  def handle_input({:button, dir, :pressed}, s) when dir in [:up, :down], do: handle_input({:scroll, dir}, s)

  def handle_input({:scroll, dir}, %{item: item} = s) when item != nil,
    do: {:ok, %{s | scroll: SandOS.Notify.View.scroll(item, s.scroll, dir, SandOS.Display.size())}}

  def handle_input({:button, :select, :pressed}, %{item: item} = s) when item != nil do
    SandOS.Notify.dismiss(item)
    close(s, "select")
  end

  def handle_input(_, s), do: {:ok, s}

  def handle_back(_) do
    SandOS.Notify.Log.add("popup closes: back")
    :close
  end

  defp close(s, why) do
    SandOS.Notify.Log.add("popup closes: " <> why)
    {:close, s}
  end

  def render(%{item: nil}), do: [{:fill, SandOS.UI.Color.white()}]
  def render(s), do: SandOS.Notify.View.render(s.item, s.scroll, SandOS.Display.size())
end
