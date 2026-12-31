defmodule SandOS.UI.Icon do
  @moduledoc """
  Icons: shapes that are drawn in any one colour. Ours are drawn in
  `art/icons` and made by `tools/make-icons.py`, 24 pixels wide and high, some
  also 16 or 48. An app can bring its own: a binary as
  `firmware/bindings/sandos_display.c` describes it.
  """

  @dir Path.expand("../../../icons", __DIR__)

  @doc "The command that draws it, its top left corner at `x`, `y`."
  def draw(icon, x, y, color, size \\ 24), do: {:icon, x, y, shape(icon, size), color}

  @doc "The shape of an icon by its name. One we don't have is the one for any app."
  def shape(icon, size \\ 24)
  def shape(icon, _size) when is_binary(icon), do: icon

  @paths Path.wildcard(Path.join(@dir, "*.icon"))

  # For mix, which does not see by itself that there are new ones.
  @doc false
  def __mix_recompile__?, do: Path.wildcard(Path.join(@dir, "*.icon")) != @paths

  for path <- @paths do
    @external_resource path
    [name, size] = path |> Path.basename(".icon") |> String.split("-")
    def shape(unquote(String.to_atom(name)), unquote(String.to_integer(size))), do: unquote(File.read!(path))
  end

  def shape(_, _), do: shape(:app, 24)
end
