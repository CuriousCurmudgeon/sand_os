defmodule SandOS.Installer do
  @moduledoc """
  Installed apps: AVM packs received over Put Bytes (or any other way),
  kept on the flash filesystem and loaded at boot.

  A pack is named after its entry module, `Elixir.MyFace.avm`; that module
  is the pack's start module and `use`s `SandOS.App`. Packs hold only the
  app's own modules: the system provides `SandOS` and the standard libraries.

  Phase 1 of the spec's install path: a pack is read into the VM heap to be
  loaded, so an installed app costs its size in RAM. Running packs in
  place from a flash partition comes with the obelix flash layout (Q1).
  """

  @compile {:no_warn_undefined, [:sandos_storage, :atomvm]}

  @key {:sand_os, :installed}

  @doc "Installed pack names, e.g. [\"Elixir.MyFace.avm\"]."
  def installed, do: SandOS.Storage.get(@key, [])

  @doc """
  Saves and loads a pack, returning its entry module. The app shows up in
  the launcher (`SandOS.Apps.add/1`).
  """
  def install(name, pack) do
    with :ok <- valid_name(name),
         {:ok, module} <- load(name, pack),
         :ok <- :sandos_storage.write_file(file(name), pack) do
      :ok = SandOS.Storage.put(@key, [name | List.delete(installed(), name)])
      {:ok, module}
    end
  end

  @doc "Loads every installed pack; returns their entry modules."
  def load_installed do
    for name <- installed(),
        {:ok, pack} <- [:sandos_storage.read_file(file(name))],
        {:ok, module} <- [load(name, pack)],
        do: module
  end

  def uninstall(name) do
    :ok = SandOS.Storage.put(@key, List.delete(installed(), name))
    :sandos_storage.delete_file(file(name))
  end

  # "Elixir.MyFace.avm" -> file "app-Elixir.MyFace.avm"
  defp file(name), do: "app-" <> name

  defp valid_name(name) do
    if byte_size(name) in 5..60 and String.ends_with?(name, ".avm"),
      do: :ok,
      else: {:error, :bad_name}
  end

  defp load(name, pack) do
    pack_name = String.to_atom(name)

    with :ok <- :atomvm.add_avm_pack_binary(pack, [{:name, pack_name}]),
         {:ok, beam} <- :atomvm.get_start_beam(pack_name) do
      module = beam |> binary_part(0, byte_size(beam) - 5) |> String.to_atom()

      case :code.ensure_loaded(module) do
        {:module, ^module} -> {:ok, module}
        other -> {:error, {:cannot_load, module, other}}
      end
    else
      error -> {:error, {:bad_pack, error}}
    end
  end
end
