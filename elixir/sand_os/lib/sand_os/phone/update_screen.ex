defmodule SandOS.Phone.UpdateScreen do
  @moduledoc """
  How far a firmware from the phone is (`SandOS.Phone.Update`). It stays until
  the update is over; when that failed, any button closes it.
  """
  # Calls and alarms may cover it, notifications not.
  use SandOS.App, name: "Update", popup: 3, swipe_back: false

  alias SandOS.UI.Color

  @shown_ms 10_000

  def init(_) do
    # What it shows comes from there: without it, it would stay forever.
    Process.monitor(Process.whereis(SandOS.Phone))
    {:ok, note(SandOS.Phone.update_subscribe())}
  end

  def handle_info({:sandos_update, status}, _), do: {:ok, note(status)}
  def handle_info(:close, :failed), do: {:close, :failed}
  def handle_info({:DOWN, _, :process, _, _}, _), do: {:ok, note(:failed)}
  def handle_info(_, status), do: {:ok, status}

  def handle_input({:button, _, :pressed}, :failed), do: {:close, :failed}
  def handle_input(_, status), do: {:ok, status}

  def handle_back(:failed), do: :close
  def handle_back(status), do: {:ok, status}

  defp note(:failed) do
    :erlang.send_after(@shown_ms, self(), :close)
    :failed
  end

  defp note(status), do: status

  def render(status), do: draw(status, SandOS.Display.size())

  @doc "The screen for a percentage, `:restarting` or `:failed`."
  def draw(:failed, {w, h}) do
    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.red()},
      {:text, 0, 2, w, "Update failed", :gothic_24_bold, Color.white(), :center},
      {:text, 0, div(h, 2) - 24, w, "The watch goes on", :gothic_18, Color.black(), :center},
      {:text, 0, div(h, 2), w, "as it was.", :gothic_18, Color.black(), :center}
    ]
  end

  def draw(status, {w, h}) do
    percent = if status == :restarting, do: 100, else: status
    y = div(h, 2)
    full = w - 40

    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 34, Color.vivid_cerulean()},
      {:text, 0, 2, w, "Updating", :gothic_24_bold, Color.white(), :center},
      {:text, 0, y - 44, w, "#{percent}%", :gothic_28_bold, Color.black(), :center},
      {:rect, 18, y, full + 4, 14, Color.black()},
      {:rect, 20, y + 2, full, 10, Color.white()},
      {:rect, 20, y + 2, div(full * percent, 100), 10, Color.vivid_cerulean()},
      {:text, 0, y + 24, w, if(status == :restarting, do: "Restarting", else: "From the phone"), :gothic_18,
       Color.dark_gray(), :center}
    ]
  end
end
