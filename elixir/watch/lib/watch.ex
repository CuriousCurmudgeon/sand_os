defmodule Watch do
  @moduledoc "Entry point of the firmware image."

  def start do
    SandOS.run(
      watchface: Clock.Digital,
      watchfaces: [Clock.Digital, Clock.Analog],
      apps: [
        Jira,
        SandOS.Notify.App,
        Stopwatch,
        SandOS.Bluetooth.App,
        SysInfo,
        SandOS.Settings.App,
        SandOS.Music.App,
        SandOS.Alarm.App,
        Devtools.HardwareTest,
        Devtools.CrashTest
      ]
    )
  end
end
