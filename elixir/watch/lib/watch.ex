defmodule Watch do
  @moduledoc "Entry point of the firmware image."

  def start do
    SandOS.run(
      watchface: Clock.Digital,
      watchfaces: [Clock.Digital, Clock.Analog, Clock.Dial, Clock.Words],
      apps: [
        Jira,
        SandOS.Notify.App,
        Stopwatch,
        SandOS.Bluetooth.App,
        SysInfo,
        SandOS.Settings.App,
        SandOS.Music.App,
        SandOS.Alarm.App,
        SandOS.QuickLaunch.App,
        SandOS.Watchfaces,
        SandOS.Timeline.App,
        SandOS.QuietTime.App,
        SandOS.Power.Menu,
        SandOS.Weather.App,
        Devtools.HardwareTest,
        Devtools.CrashTest
      ]
    )
  end
end
