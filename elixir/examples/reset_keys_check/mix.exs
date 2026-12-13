defmodule ResetKeysCheck.MixProject do
  use Mix.Project

  def project do
    [
      app: :reset_keys_check,
      version: "0.1.0",
      elixir: "~> 1.17",
      # AtomVM brings its own protocol implementations (exavmlib); the
      # host's consolidated protocols must not end up in the pack.
      consolidate_protocols: false,
      deps: []
    ]
  end

  def application, do: []
end
