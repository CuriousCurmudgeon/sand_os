defmodule SandOS.Notify.Call do
  @moduledoc """
  An iPhone rings. Up answers, on the phone; Down declines; Back only stops the
  vibration. It closes when the phone stops ringing.
  """
  use SandOS.App, name: "Call", popup: 3

  alias SandOS.Notify
  alias SandOS.UI.{Color, Icon}

  @vibrate_every_ms 3000
  # Should the phone never say that it stopped.
  @times 20

  def init(_) do
    :ok = Notify.subscribe()
    send(self(), {:vibrate, @times})
    {:ok, Enum.find(Notify.list(), &Notify.call?/1)}
  end

  # It stopped ringing before this came up.
  def handle_info({:vibrate, _}, nil), do: {:close, nil}
  def handle_info({:vibrate, 0}, call), do: {:close, call}

  def handle_info({:vibrate, times}, call) do
    unless SandOS.QuietTime.on?() do
      SandOS.Power.vibrate(:long)
      SandOS.Power.light_on()
    end

    :erlang.send_after(@vibrate_every_ms, self(), {:vibrate, times - 1})
    {:ok, call}
  end

  def handle_info({:sandos_notify, :removed, id}, %{id: id} = call), do: {:close, call}
  def handle_info({:sandos_notify, :changed, id, item}, %{id: id}), do: {:ok, item}
  def handle_info(_, call), do: {:ok, call}

  def handle_input({:button, :up, :pressed}, call), do: act(call, :positive)
  def handle_input({:button, :down, :pressed}, call), do: act(call, :negative)
  def handle_input(_, call), do: {:ok, call}

  # The phone removes the notification, which closes this.
  defp act(call, action) do
    if call != nil and action in Notify.offers(call), do: SandOS.Ancs.perform(call.id, action)
    {:ok, call}
  end

  def render(nil), do: [{:fill, Color.white()}]
  def render(call), do: draw(call, SandOS.Display.size())

  def draw(call, {w, h}) do
    {who, _, _} = Notify.summary(call)
    offers = Notify.offers(call)
    {icon, _} = Notify.Look.of(call)

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.islamic_green()},
      Icon.draw(icon, 6, 5, Color.white()),
      {:text, 0, 2, w, Map.get(call.attributes, :app) || "Call", :gothic_24_bold, Color.white(), :center}
    ] ++
      for({{line, font}, i} <- Enum.with_index(Notify.View.wrap(who, :gothic_28_bold, w - 12)),
        i < 3,
        do: {:text, 6, 48 + i * 30, w - 12, line, font, Color.black(), :center}
      ) ++
      if(:positive in offers, do: [{:text, 0, h - 72, w - 8, "Up: answer", :gothic_24_bold, Color.islamic_green(), :right}], else: []) ++
      if(:negative in offers, do: [{:text, 0, h - 40, w - 8, "Down: decline", :gothic_24_bold, Color.red(), :right}], else: [])
  end
end
