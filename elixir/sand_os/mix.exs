defmodule SandOS.MixProject do
  use Mix.Project

  def project do
    [
      app: :sand_os,
      version: "0.1.0",
      elixir: "~> 1.17",
      # AtomVM brings its own protocol implementations (exavmlib).
      consolidate_protocols: false,
      deps: []
    ]
  end

  def application, do: []
end
