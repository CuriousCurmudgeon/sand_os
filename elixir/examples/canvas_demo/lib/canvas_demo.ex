defmodule CanvasDemo do
  @moduledoc "Draws every canvas primitive once, for a screenshot."

  @compile {:no_warn_undefined, :sandos_display}

  # ARGB2222, opaque
  defp rgb(r, g, b), do: 0xC0 + r * 16 + g * 4 + b

  def start do
    {w, h} = :sandos_display.info()
    IO.puts("display #{w}x#{h}")

    :ok =
      :sandos_display.render([
        {:fill, rgb(0, 0, 1)},
        {:rect, 10, 10, 60, 30, rgb(3, 0, 0)},
        {:frame, 80, 10, 60, 30, rgb(3, 3, 0)},
        {:circle, 170, 25, 15, rgb(0, 3, 0)},
        {:ring, 170, 25, 20, rgb(3, 3, 3)},
        {:line, 0, 50, 199, 60, rgb(0, 3, 3)},
        {:text, 0, 70, w, "12:34", :leco_42_numbers, rgb(3, 3, 3), :center},
        {:text, 0, 120, w, "Friday 28 Nov", :gothic_24_bold, rgb(3, 2, 0), :center},
        {:text, 4, 155, "Gothic 18: Hello, Pebble!", :gothic_18, rgb(3, 3, 3)},
        {:text, 4, 178, "Gothic 14 — ünïcödé ✓", :gothic_14, rgb(2, 2, 3)},
        {:clip, 0, 200, 100, 28},
        {:fill, rgb(3, 0, 3)},
        {:clip, :none},
        {:text, 0, 200, w, "right", :gothic_24, rgb(3, 3, 3), :right}
      ])

    :ok = :sandos_display.flush()

    receive do
      {:sandos_display, :flushed} -> IO.puts("flushed")
    after
      2000 -> IO.puts("flush timed out")
    end

    IO.puts("text_width(\"12:34\", leco_42) = #{:sandos_display.text_width("12:34", :leco_42_numbers)}")
    Process.sleep(60_000)
  end
end
