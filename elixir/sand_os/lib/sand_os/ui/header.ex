defmodule SandOS.UI.Header do
  @moduledoc "The top of a screen: the status bar and a title, on one colour."

  alias SandOS.UI
  alias SandOS.UI.{Color, Icon, StatusBar}

  @title_h 30

  @doc "Where what is below it can start."
  def height, do: StatusBar.height() + @title_h + 2

  def render(title, w, color \\ Color.vivid_cerulean()) do
    [
      {:rect, 0, 0, w, StatusBar.height() + @title_h, color},
      {:text, 0, StatusBar.height() - 2, w, title, :gothic_24_bold, Color.white(), :center}
      | StatusBar.render(w, Color.white())
    ]
  end

  @doc "A whole screen that has nothing to show, and says so."
  def empty(title, icon, text, note, {w, _h}) do
    [{:fill, Color.white()} | render(title, w)] ++
      [
        Icon.draw(icon, div(w, 2) - 12, 82, Color.dark_gray()),
        {:text, 0, 112, w, text, :gothic_24_bold, Color.black(), :center},
        {:text, 0, 144, w, note, :gothic_18, Color.dark_gray(), :center}
      ]
  end

  @doc "As `render/3`, for a title that may be too long."
  def fit(title, w, color), do: render(UI.fit(title, :gothic_24_bold, w - 12), w, color)
end
