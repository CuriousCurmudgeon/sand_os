defmodule RestartCheck.MixProject do
  use Mix.Project

  def project do
    [
      app: :restart_check,
      version: "0.1.0",
      elixir: "~> 1.17",
      # AtomVM brings its own protocol implementations (exavmlib); the
      # host's consolidated protocols must not end up in the pack.
      consolidate_protocols: false,
      deps: [{:sand_os, path: "../../sand_os"}]
    ]
  end

  def application, do: []
end
