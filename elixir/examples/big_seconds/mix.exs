defmodule BigSeconds.MixProject do
  use Mix.Project

  # An installable watchface: built with tools/pos-app.sh, installed with
  # tools/pos-install.py. Not part of the firmware image.
  def project do
    [
      app: :big_seconds,
      version: "0.1.0",
      elixir: "~> 1.17",
      consolidate_protocols: false,
      deps: [{:pos, path: "../../pos"}]
    ]
  end

  def application, do: []
end
