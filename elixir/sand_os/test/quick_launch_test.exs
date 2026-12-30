defmodule SandOS.QuickLaunchTest do
  use ExUnit.Case, async: true

  alias SandOS.QuickLaunch
  alias SandOS.QuickLaunch.App

  @chosen %{{:press, :up} => One, {:hold, :up} => Two, {:hold, :select} => Three}

  test "a press acts at once where nothing is on the hold" do
    assert QuickLaunch.pressed(:select, %{}) == {:open, SandOS.Launcher}
    assert QuickLaunch.pressed(:down, %{{:press, :down} => One}) == {:open, One}
    assert QuickLaunch.pressed(:down, @chosen) == nil
    assert QuickLaunch.pressed(:back, @chosen) == nil
  end

  test "otherwise it waits for the hold or the release" do
    assert QuickLaunch.pressed(:up, @chosen) == :wait
    assert QuickLaunch.held(:up, @chosen) == {:open, Two}
    assert QuickLaunch.released(:up, :up, @chosen) == {:open, One}
    assert QuickLaunch.released(:select, :select, @chosen) == {:open, SandOS.Launcher}
    assert QuickLaunch.released(:down, :up, @chosen) == nil
  end

  test "choosing and emptying" do
    assert QuickLaunch.choose(%{}, {:press, :up}, One) == %{{:press, :up} => One}
    assert QuickLaunch.choose(%{{:press, :up} => One}, {:press, :up}, nil) == %{}
  end

  test "the setup lists the buttons, then the apps, the chosen one selected" do
    {:ok, s} = App.init(%{apps: [App, SandOS.Notify.App], quick_launch: %{{:press, :down} => SandOS.Notify.App}})
    assert ["Up", "Down: Notifications" | _] = s.menu.items
    {:ok, s} = App.handle_input({:button, :down, :pressed}, s)
    {:ok, s} = App.handle_input({:button, :select, :pressed}, s)
    assert s.menu == %{title: "Down", items: ["Nothing", "Notifications"], selected: 1}
    {:ok, s} = App.handle_back(s)
    assert s.menu.selected == 1
    assert App.handle_back(s) == :close
  end
end
