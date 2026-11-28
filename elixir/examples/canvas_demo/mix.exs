defmodule CanvasDemo.MixProject do
  use Mix.Project

  def project do
    [
      app: :canvas_demo,
      version: "0.1.0",
      elixir: "~> 1.17",
      consolidate_protocols: false,
      deps: []
    ]
  end

  def application, do: []
end
