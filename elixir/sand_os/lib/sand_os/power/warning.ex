defmodule SandOS.Power.Warning do
  @moduledoc "Says that the battery runs low. Any button closes it, and so does the charger."
  use SandOS.App, name: "Battery low", popup: 1

  alias SandOS.UI.Color

  def init(_) do
    :ok = SandOS.Power.subscribe()
    {:ok, SandOS.Power.battery()}
  end

  def handle_info({:sandos_power, :battery, %{plugged: true} = battery}, _), do: {:close, battery}
  def handle_info({:sandos_power, :battery, battery}, _), do: {:ok, battery}
  def handle_info(_, battery), do: {:ok, battery}

  def handle_input({:button, _, :pressed}, battery), do: {:close, battery}
  def handle_input(_, battery), do: {:ok, battery}

  def render(battery), do: draw(battery.percent, SandOS.Display.size())

  def draw(percent, {w, h}) do
    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.red()},
      {:text, 0, 2, w, "Battery low", :gothic_24_bold, Color.white(), :center},
      {:text, 0, 100, w, "#{percent}%", :gothic_28_bold, Color.black(), :center},
      {:text, 0, h - 60, w, "Charge the watch soon", :gothic_18, Color.dark_gray(), :center}
      | outline(div(w, 2) - 32, 54, Color.red())
    ]
  end

  @doc "An almost empty battery, 64 x 32, its corner at `x`, `y`."
  def outline(x, y, color) do
    [
      {:rect, x, y, 60, 3, color},
      {:rect, x, y + 29, 60, 3, color},
      {:rect, x, y, 3, 32, color},
      {:rect, x + 57, y, 3, 32, color},
      {:rect, x + 60, y + 10, 4, 12, color},
      {:rect, x + 6, y + 6, 6, 20, color}
    ]
  end
end
