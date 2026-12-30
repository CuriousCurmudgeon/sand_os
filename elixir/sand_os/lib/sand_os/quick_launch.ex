defmodule SandOS.QuickLaunch do
  @moduledoc """
  Apps that a button opens from the watchface: a press of Up or Down, or any
  button held. Select always opens the launcher. The user chooses them in
  `SandOS.QuickLaunch.App`; `SandOS.Apps` acts on them.

  A slot is `{:press | :hold, button}`; what is chosen is a map of slots to
  modules, kept in `SandOS.Storage`.
  """

  @key {:sand_os, :quick_launch}
  @slots [
    {{:press, :up}, "Up"},
    {{:press, :down}, "Down"},
    {{:hold, :up}, "Hold Up"},
    {{:hold, :select}, "Hold Select"},
    {{:hold, :down}, "Hold Down"},
    {{:hold, :back}, "Hold Back"}
  ]

  @doc "All slots, each with its name."
  def slots, do: @slots

  def load, do: SandOS.Storage.get(@key, %{})
  def save(chosen), do: SandOS.Storage.put(@key, chosen)

  @doc "`chosen` with `module` in `slot`; nil empties it."
  def choose(chosen, slot, nil), do: Map.delete(chosen, slot)
  def choose(chosen, slot, module), do: Map.put(chosen, slot, module)

  @doc """
  What a button on the watchface does: `{:open, module}`, `:wait` to find out
  whether it is held (then call `held/2`, or `released/3` if it is let go
  first), or nil.
  """
  def pressed(button, chosen) do
    if Map.has_key?(chosen, {:hold, button}), do: :wait, else: press(button, chosen)
  end

  def held(button, chosen), do: open(Map.get(chosen, {:hold, button}))

  @doc "`waiting` is the button waited for, or nil."
  def released(button, button, chosen), do: press(button, chosen)
  def released(_, _, _), do: nil

  defp press(:select, _), do: {:open, SandOS.Launcher}
  defp press(button, chosen), do: open(Map.get(chosen, {:press, button}))

  defp open(nil), do: nil
  defp open(module), do: {:open, module}
end
