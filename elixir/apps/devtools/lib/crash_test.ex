defmodule Devtools.CrashTest do
  @moduledoc """
  Crashes on purpose, to check that a crashing app never takes the watch
  down: select raises, down exits with an error, up eats memory until its
  heap limit.
  """
  use SandOS.App, name: "Crash test", icon: :bug

  alias SandOS.UI.Color

  def init(_), do: {:ok, nil}

  def handle_input({:button, :select, :pressed}, _), do: raise("crash test: raise")
  def handle_input({:button, :down, :pressed}, _), do: exit(:crash_test)
  def handle_input({:button, :up, :pressed}, _), do: {:ok, grow([])}
  def handle_input(_, s), do: {:ok, s}

  defp grow(acc), do: grow([:erlang.make_tuple(64, 0) | acc])

  def render(_) do
    {w, _} = SandOS.Display.size()

    [
      {:fill, Color.red()},
      {:text, 0, 60, w, "Crash test", :gothic_28_bold, Color.white(), :center},
      {:text, 0, 110, w, "SELECT raises", :gothic_18, Color.white(), :center},
      {:text, 0, 134, w, "DOWN exits", :gothic_18, Color.white(), :center},
      {:text, 0, 158, w, "UP eats memory", :gothic_18, Color.white(), :center}
    ]
  end
end
