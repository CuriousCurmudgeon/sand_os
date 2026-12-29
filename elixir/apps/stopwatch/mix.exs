defmodule Stopwatch.MixProject do
  use Mix.Project

  def project do
    [
      app: :stopwatch,
      version: "0.1.0",
      elixir: "~> 1.17",
      consolidate_protocols: false,
      deps: [{:sandos, path: "../../sandos"}]
    ]
  end

  def application, do: []
end
