defmodule SandOS.WatchfacesTest do
  use ExUnit.Case, async: true

  alias SandOS.Launcher

  test "the launcher lists the apps" do
    {:ok, s} = Launcher.init(%{apps: [SandOS.Watchfaces, SandOS.Notify.App]})
    assert s.menu.items == [{:icon, :watch, "Watchfaces"}, {:icon, :bell, "Notifications"}]
  end
end
