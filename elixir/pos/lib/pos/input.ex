defmodule Pos.Input do
  @moduledoc """
  Routes buttons and touch to one process at a time, the focus, which
  `Pos.Apps` sets. Events are `{:pos_input, event}` with event one of

      {:button, :up | :down | :select | :back, :pressed | :released}
      {:touch, :down | :move | :up, x, y}
      {:gesture, :tap | :double_tap | :palm}
      {:gesture, :shake}

  A shake of the wrist lights the watch up, as on Pebble; so does any
  button.
  """
  use GenServer

  @compile {:no_warn_undefined, [:pos_input, :pos_accel]}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def set_focus(pid), do: GenServer.call(__MODULE__, {:set_focus, pid})

  @impl true
  def init(_) do
    :ok = :pos_input.subscribe()

    case :pos_accel.subscribe() do
      :ok -> :ok
      {:error, errno} -> IO.puts("pos: no shake detection (#{errno})")
    end

    {:ok, %{focus: nil}}
  end

  @impl true
  def handle_call({:set_focus, pid}, _from, state), do: {:reply, :ok, %{state | focus: pid}}

  @impl true
  # Any button lights the watch up, whoever has the focus.
  def handle_info({:pos_input, {:button, _, :pressed}} = msg, state) do
    Pos.Power.light_on()
    forward(msg, state)
  end

  def handle_info({:pos_accel, {:shake, _axis, _dir}}, state) do
    Pos.Power.light_on()
    forward({:pos_input, {:gesture, :shake}}, state)
  end

  def handle_info({:pos_accel, _}, state), do: {:noreply, state}

  def handle_info(msg, state), do: forward(msg, state)

  defp forward({:pos_input, _event} = msg, %{focus: pid} = state) when is_pid(pid) do
    send(pid, msg)
    {:noreply, state}
  end

  defp forward(_msg, state), do: {:noreply, state}
end
