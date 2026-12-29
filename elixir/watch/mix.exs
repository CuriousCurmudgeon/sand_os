defmodule Watch.MixProject do
  use Mix.Project

  # The firmware image: the system plus the built-in watchfaces and apps.
  def project do
    [
      app: :watch,
      version: "0.1.0",
      elixir: "~> 1.17",
      consolidate_protocols: false,
      deps: [
        {:sand_os, path: "../sand_os"},
        {:clock, path: "../apps/clock"},
        {:sysinfo, path: "../apps/sysinfo"},
        {:stopwatch, path: "../apps/stopwatch"},
        {:devtools, path: "../apps/devtools"},
        {:jira, path: "../apps/jira"}
      ]
    ]
  end

  def application, do: []
end
