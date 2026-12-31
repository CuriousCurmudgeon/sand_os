# Stands in for firmware/bindings/sandos_display.c on the host: a render during
# a flush is refused, as there.
defmodule :sandos_display do
  # Every character is 8 pixels wide.
  def text_width(text, _font), do: 8 * length(String.to_charlist(text))

  def text_fit(text, _font, width),
    do: text |> String.to_charlist() |> Enum.take(div(width, 8)) |> List.to_string() |> byte_size()

  def render(commands) do
    update(fn s ->
      if s.flushing do
        {:busy, s}
      else
        send(s.log, {:render, commands})
        {:ok, %{s | dirty: true}}
      end
    end)
  end

  def flush do
    update(fn s ->
      cond do
        s.flushing ->
          {:busy, s}

        not s.dirty ->
          {:nothing, s}

        true ->
          send(s.log, :flush)
          {:ok, %{s | flushing: true, dirty: false}}
      end
    end)
  end

  defp update(fun), do: Agent.get_and_update(:persistent_term.get(:fake_display), fun)
end

# Flash of whoever calls it, empty at first.
defmodule :sandos_storage do
  def get(key), do: Process.get({:flash, key}, :undefined)

  def put(key, value) do
    Process.put({:flash, key}, {:ok, value})
    :ok
  end

  def read_file(name), do: Process.get({:file, name}, {:error, -2})

  def write_file(name, data) do
    Process.put({:file, name}, {:ok, data})
    :ok
  end
end

# The backlight and the light sensor, for whoever calls it.
defmodule :sandos_power do
  def backlight(brightness), do: said({:backlight, brightness}, :ok)
  def light, do: said(:measure, Process.get(:sensor, :ok))

  defp said(what, answer) do
    send(self(), what)
    answer
  end
end

# The iPhone's notification service, for whoever calls it.
defmodule :sandos_ancs do
  def get_notif(uid), do: said({:get_notif, uid})
  def listen_again, do: said(:listen_again)
  def cancel, do: said(:cancel)

  defp said(what) do
    send(self(), what)
    :ok
  end
end

ExUnit.start()
