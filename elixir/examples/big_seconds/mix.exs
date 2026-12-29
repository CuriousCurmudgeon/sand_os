defmodule BigSeconds.MixProject do
  use Mix.Project

  # An installable watchface: built with tools/sandos-app.sh, installed with
  # tools/sandos-install.py. Not part of the firmware image.
  def project do
    [
      app: :big_seconds,
      version: "0.1.0",
      elixir: "~> 1.17",
      consolidate_protocols: false,
      deps: [{:sand_os, path: "../../sand_os"}]
    ]
  end

  def application, do: []
end
