defmodule SandOS.Phone.Screenshot do
  @moduledoc """
  Sends what is on the screen to the phone, as PebbleOS does: the phone app's
  screenshots and `pebble screenshot` ask for it.

  A process of its own, so that pings and notifications are answered while
  the picture's 45 KB trickle out. It takes a copy first: the screen goes on
  changing meanwhile.
  """
  alias SandOS.Phone.Codec

  @compile {:no_warn_undefined, [:sandos_display, :sandos_pp]}

  @chunk 1000
  # -EAGAIN: no room yet.
  @again -11
  @wait_ms 30
  # Gives up on a link that takes nothing for this long.
  @tries 200

  def start, do: spawn_monitor(fn -> run() end)

  defp run do
    size = :sandos_display.info()

    case pixels() do
      {:ok, pixels} ->
        [first | rest] = chunks(pixels)

        if push(Codec.encode({:screenshot, size, first})),
          do: Enum.all?(rest, &push(Codec.encode({:screenshot_more, &1})))

      :error ->
        push(Codec.encode({:screenshot_error, :no_memory}))
    end
  end

  defp pixels do
    {:ok, :sandos_display.pixels()}
  rescue
    _ -> :error
  end

  @doc false
  def chunks(<<chunk::binary-size(@chunk), rest::binary>>) when rest != "", do: [chunk | chunks(rest)]
  def chunks(last), do: [last]

  defp push(message, tries \\ @tries)
  defp push(_, 0), do: false

  defp push({endpoint, payload} = message, tries) do
    case :sandos_pp.send_bulk(endpoint, payload) do
      :ok ->
        true

      {:error, @again} ->
        Process.sleep(@wait_ms)
        push(message, tries - 1)

      {:error, _} ->
        false
    end
  end
end
