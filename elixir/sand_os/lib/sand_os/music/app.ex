defmodule SandOS.Music.App do
  @moduledoc """
  What plays on the phone. Select plays and pauses; up and down go to the
  track before and after, and held change the volume.
  """
  use SandOS.App, name: "Music"

  alias SandOS.Music
  alias SandOS.UI
  alias SandOS.UI.Color

  @hold_ms 500
  @repeat_ms 300

  # :held is {button, timer, turned?} while up or down is pressed: turned?
  # once it has changed the volume.
  def init(_), do: {:ok, tick(%{info: Music.subscribe(), held: nil, ticking: false})}

  def handle_info({:sandos_music, info}, s) do
    if info.title != s.info.title, do: IO.puts("sandos: playing #{info.title}")
    {:ok, tick(%{s | info: info})}
  end

  def handle_info({:hold, button}, %{held: {button, _, _}} = s) do
    Music.command(if button == :up, do: :volume_up, else: :volume_down)
    {:ok, %{s | held: {button, :erlang.send_after(@repeat_ms, self(), {:hold, button}), true}}}
  end

  def handle_info(_, s), do: {:ok, s}

  def handle_input({:button, :select, :pressed}, s) do
    Music.command(:toggle)
    {:ok, s}
  end

  def handle_input({:button, button, :pressed}, s) when button in [:up, :down] do
    cancel(s.held)
    {:ok, %{s | held: {button, :erlang.send_after(@hold_ms, self(), {:hold, button}), false}}}
  end

  def handle_input({:button, button, :released}, %{held: {button, _, turned?}} = s) do
    cancel(s.held)
    unless turned?, do: Music.command(if button == :up, do: :previous, else: :next)
    {:ok, %{s | held: nil}}
  end

  def handle_input(_, s), do: {:ok, s}

  defp cancel({_, timer, _}), do: :erlang.cancel_timer(timer)
  defp cancel(_), do: :ok

  # The time only moves while it plays.
  defp tick(%{info: %{playing: playing}, ticking: playing} = s), do: s

  defp tick(%{info: %{playing: playing}} = s) do
    if playing, do: SandOS.Time.subscribe(:second), else: SandOS.Time.unsubscribe(:second)
    %{s | ticking: playing}
  end

  def render(s), do: draw(s.info, Music.elapsed(s.info, Music.now()), SandOS.Display.size())

  @margin 10

  def draw(info, elapsed, {w, h}) do
    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.orange()},
      {:text, 0, 2, w, "Music", :gothic_24_bold, Color.white(), :center}
    ] ++ body(info, elapsed, w, h)
  end

  defp body(%{available: false}, _, w, _), do: message("No iPhone connected", w)
  defp body(%{title: "", artist: ""}, _, w, _), do: message("Nothing playing", w)

  defp body(info, elapsed, w, h) do
    lines = UI.wrap(info.title, :gothic_28_bold, w - 2 * @margin, 2)

    title =
      for {line, i} <- Enum.with_index(lines),
          do: {:text, @margin, 72 + i * 30, line, :gothic_28_bold, Color.black()}

    [{:text, @margin, 42, UI.fit(info.artist, :gothic_24, w - 2 * @margin), :gothic_24, Color.dark_gray()}] ++
      title ++ progress(info, elapsed, w, h - 66) ++ foot(info, w, h - 26)
  end

  defp progress(%{duration: 0}, elapsed, _w, y),
    do: [{:text, @margin, y + 10, time(elapsed), :gothic_18, Color.black()}]

  defp progress(%{duration: duration}, elapsed, w, y) do
    full = w - 2 * @margin

    [
      {:rect, @margin, y, full, 6, Color.light_gray()},
      {:rect, @margin, y, div(full * elapsed, duration), 6, Color.orange()},
      {:text, @margin, y + 10, time(elapsed), :gothic_18, Color.black()},
      {:text, @margin, y + 10, full, time(duration), :gothic_18, Color.black(), :right}
    ]
  end

  defp foot(info, w, y) do
    volume = if info.volume, do: "  Volume #{info.volume}%", else: ""
    state = if info.playing, do: "Playing", else: "Paused"
    [{:text, 0, y, w, state <> volume, :gothic_18_bold, Color.dark_gray(), :center}]
  end

  defp message(text, w), do: [{:text, 0, 96, w, text, :gothic_24, Color.black(), :center}]

  @doc "Seconds as `\"3:05\"`."
  def time(seconds), do: "#{div(seconds, 60)}:#{UI.two_digits(rem(seconds, 60))}"
end
