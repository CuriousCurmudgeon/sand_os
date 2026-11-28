defmodule Watch do
  @moduledoc "Entry point of the firmware image."

  def start do
    Pos.run(
      watchface: Clock.Digital,
      watchfaces: [Clock.Digital, Clock.Analog],
      apps: [Stopwatch, SysInfo, Devtools.CrashTest]
    )
  end
end
