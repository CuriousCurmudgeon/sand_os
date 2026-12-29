defmodule Devtools.MixProject do
  use Mix.Project

  def project do
    [
      app: :devtools,
      version: "0.1.0",
      elixir: "~> 1.17",
      consolidate_protocols: false,
      deps: [{:sand_os, path: "../../sand_os"}]
    ]
  end

  def application, do: []
end
