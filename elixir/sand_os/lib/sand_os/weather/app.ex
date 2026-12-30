defmodule SandOS.Weather.App do
  @moduledoc "The weather at one place, now, today and tomorrow. Up and Down go through the places."
  use SandOS.App, name: "Weather"

  alias SandOS.{UI, Weather}
  alias SandOS.UI.Color

  # Older than this it says from when it is.
  @old_s 3 * 3600

  def init(_) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, load(%{index: 0})}
  end

  # The phone may have sent something new.
  defp load(s) do
    places = Weather.places()
    %{index: max(0, min(s.index, length(places) - 1)), places: places}
  end

  def handle_info({:sandos_time, :minute, _}, s), do: {:ok, load(s)}
  def handle_info(_, s), do: {:ok, s}

  def handle_input({:button, :up, :pressed}, s), do: {:ok, %{s | index: max(0, s.index - 1)}}

  def handle_input({:button, :down, :pressed}, s),
    do: {:ok, %{s | index: max(0, min(length(s.places) - 1, s.index + 1))}}

  def handle_input({:tap, _, _}, s), do: {:ok, %{s | index: rem(s.index + 1, max(1, length(s.places)))}}
  def handle_input(_, s), do: {:ok, s}

  def render(%{places: []}) do
    {w, _} = SandOS.Display.size()

    [
      {:fill, Color.white()},
      {:text, 0, 80, w, "No weather yet", :gothic_24_bold, Color.black(), :center},
      {:text, 0, 112, w, "It comes from the phone app", :gothic_18, Color.dark_gray(), :center}
    ]
  end

  def render(s) do
    age = :erlang.system_time(:second) - Enum.at(s.places, s.index).updated
    draw(Enum.at(s.places, s.index), s.index, length(s.places), age, SandOS.Display.size())
  end

  @margin 10

  def draw(place, index, count, age, {w, h}) do
    {high, low} = place.today
    {type, high2, low2} = place.tomorrow
    wide = w - 2 * @margin

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, color(place.type)},
      {:text, 0, 2, w, UI.fit(place.name, :gothic_24_bold, wide), :gothic_24_bold, Color.white(), :center},
      {:text, @margin, 40, degrees(place.now), :leco_42_numbers, Color.black()},
      {:text, @margin, 88, UI.fit(place.says, :gothic_24_bold, wide), :gothic_24_bold, Color.black()},
      {:text, @margin, 114, range(high, low), :gothic_24, Color.dark_gray()},
      {:rect, @margin, 148, wide, 1, Color.light_gray()},
      {:text, @margin, 150, "Tomorrow", :gothic_18_bold, Color.dark_gray()},
      {:text, @margin, 168, UI.fit(Weather.words(type), :gothic_24_bold, wide), :gothic_24_bold, Color.black()},
      {:text, @margin, 194, range(high2, low2), :gothic_24, Color.dark_gray()}
    ] ++
      if(count > 1, do: [{:text, 0, 150, w - @margin, "#{index + 1} of #{count}", :gothic_18, Color.dark_gray(), :right}], else: []) ++
      if(age > @old_s, do: [{:text, 0, h - 20, w - 4, ago(age), :gothic_18, Color.red(), :right}], else: [])
  end

  defp degrees(nil), do: "--"
  defp degrees(t), do: Integer.to_string(t)

  @doc "Highest and lowest: `\"24° / 15°\"`."
  def range(nil, nil), do: ""
  def range(high, low), do: degrees(high) <> "° / " <> degrees(low) <> "°"

  @doc false
  def ago(age) when age < 2 * 86_400, do: "#{div(age, 3600)} h old"
  def ago(age), do: "#{div(age, 86_400)} days old"

  defp color(7), do: Color.orange()
  defp color(type) when type in [2, 3, 4, 5, 8], do: Color.blue()
  defp color(_), do: Color.vivid_cerulean()
end
