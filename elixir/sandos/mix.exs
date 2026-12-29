defmodule SandOS.MixProject do
  use Mix.Project

  def project do
    [
      app: :sandos,
      version: "0.1.0",
      elixir: "~> 1.17",
      # AtomVM brings its own protocol implementations (exavmlib).
      consolidate_protocols: false,
      deps: []
    ]
  end

  def application, do: []
end
