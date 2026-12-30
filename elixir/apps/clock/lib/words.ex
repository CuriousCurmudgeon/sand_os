defmodule Clock.Words do
  @moduledoc "The time in words, to the minute: ten / forty / two."
  use SandOS.App, type: :watchface, name: "Words"

  alias SandOS.UI.Color

  @small ~w(zero one two three four five six seven eight nine ten eleven twelve thirteen
            fourteen fifteen sixteen seventeen eighteen nineteen)
  @tens ~w(- - twenty thirty forty fifty)

  def init(_arg) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, SandOS.Time.now()}
  end

  def handle_info({:sandos_time, :minute, now}, _), do: {:ok, now}
  def handle_info(_, now), do: {:ok, now}

  def render({{_y, mon, day} = date, time}) do
    {_w, h} = SandOS.Display.size()
    [hour | minutes] = lines(time)
    date = "#{SandOS.Time.day_name(date)} #{day} #{SandOS.Time.month_name(mon)}"

    [{:fill, Color.black()}, {:text, 12, 40, hour, :gothic_28_bold, Color.orange()}] ++
      for({text, i} <- Enum.with_index(minutes), do: {:text, 12, 76 + i * 36, text, :gothic_28, Color.white()}) ++
      [{:text, 12, h - 40, date, :gothic_18, Color.light_gray()}]
  end

  @doc "The hour, then the minutes in one or two lines."
  def lines({h, m, _}), do: [word(twelve(h)) | minutes(m)]

  defp minutes(0), do: ["o'clock"]
  defp minutes(m) when m < 10, do: ["oh " <> word(m)]
  defp minutes(m) when m < 20, do: [word(m)]

  defp minutes(m) do
    ten = Enum.at(@tens, div(m, 10))
    if rem(m, 10) == 0, do: [ten], else: [ten, word(rem(m, 10))]
  end

  defp word(n), do: Enum.at(@small, n)

  defp twelve(h), do: if(rem(h, 12) == 0, do: 12, else: rem(h, 12))
end
