defmodule Watch do
  @moduledoc "Entry point of the firmware image."

  def start do
    Pos.run(watchface: Clock.Digital, apps: [SysInfo])
  end
end
