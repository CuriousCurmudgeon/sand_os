defmodule SandOS.PowerMenuTest do
  use ExUnit.Case, async: true

  alias SandOS.Power.Menu

  defp press(s, button), do: Menu.handle_input({:button, button, :pressed}, s) |> elem(1)

  test "nothing happens without a yes" do
    {:ok, s} = Menu.init([])
    asked = s |> press(:down) |> press(:select)
    assert asked.ask == :shut_down
    assert press(asked, :down) == %{asked | ask: nil}
    assert press(asked, :select) == %{asked | ask: nil}
    assert Menu.handle_back(asked) == {:ok, %{asked | ask: nil}}
    refute_received {:go, _}
  end

  test "up does it, once, and then nothing stops it" do
    {:ok, s} = Menu.init([])
    doing = s |> press(:select) |> press(:up)
    assert doing.doing == :restart
    assert press(doing, :up) == doing
    assert Menu.handle_back(doing) == {:ok, doing}
    assert_receive {:go, :restart}, 2000
    refute_receive {:go, _}, 800
  end
end
