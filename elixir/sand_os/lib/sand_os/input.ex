defmodule SandOS.Input do
  @moduledoc """
  Routes buttons and touch to one process at a time, the focus, which
  `SandOS.Apps` sets. Events are `{:sandos_input, event}` with event one of

      {:button, :up | :down | :select | :back, :pressed | :released}
      {:touch, :down | :move | :up, x, y}
      {:gesture, :tap | :double_tap | :palm}
      {:gesture, :shake}

  A shake of the wrist lights the watch up, as on Pebble, unless the user
  turned that off; so does any button.
  """
  use GenServer

  @compile {:no_warn_undefined, [:sandos_input, :sandos_accel]}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def set_focus(pid), do: GenServer.call(__MODULE__, {:set_focus, pid})

  @impl true
  def init(_) do
    :ok = :sandos_input.subscribe()

    case :sandos_accel.subscribe() do
      :ok -> :ok
      {:error, errno} -> IO.puts("sandos: no shake detection (#{errno})")
    end

    {:ok, %{focus: SandOS.Keep.get({:input, :focus}, nil)}}
  end

  @impl true
  def handle_call({:set_focus, pid}, _from, state) do
    SandOS.Keep.put({:input, :focus}, pid)
    {:reply, :ok, %{state | focus: pid}}
  end

  @impl true
  # Any button lights the watch up, whoever has the focus.
  def handle_info({:sandos_input, {:button, _, :pressed}} = msg, state) do
    SandOS.Power.light_on()
    forward(msg, state)
  end

  def handle_info({:sandos_accel, {:shake, _axis, _dir}}, state) do
    if SandOS.Settings.get(:shake_light), do: SandOS.Power.light_on()
    forward({:sandos_input, {:gesture, :shake}}, state)
  end

  def handle_info({:sandos_accel, _}, state), do: {:noreply, state}

  def handle_info(msg, state), do: forward(msg, state)

  defp forward({:sandos_input, _event} = msg, %{focus: pid} = state) when is_pid(pid) do
    send(pid, msg)
    {:noreply, state}
  end

  defp forward(_msg, state), do: {:noreply, state}
end
