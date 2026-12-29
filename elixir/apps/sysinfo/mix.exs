defmodule SysInfo.MixProject do
  use Mix.Project

  def project do
    [
      app: :sysinfo,
      version: "0.1.0",
      elixir: "~> 1.17",
      consolidate_protocols: false,
      deps: [{:sand_os, path: "../../sand_os"}]
    ]
  end

  def application, do: []
end
