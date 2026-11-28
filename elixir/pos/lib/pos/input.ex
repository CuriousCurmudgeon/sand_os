defmodule Pos.Input do
  @moduledoc """
  Routes buttons and touch to one process at a time, the focus, which
  `Pos.Apps` sets. Events are `{:pos_input, event}` with event one of

      {:button, :up | :down | :select | :back, :pressed | :released}
      {:touch, :down | :move | :up, x, y}
      {:gesture, :tap | :double_tap | :palm}
  """
  use GenServer

  @compile {:no_warn_undefined, :pos_input}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  def set_focus(pid), do: GenServer.call(__MODULE__, {:set_focus, pid})

  @impl true
  def init(_) do
    :ok = :pos_input.subscribe()
    {:ok, %{focus: nil}}
  end

  @impl true
  def handle_call({:set_focus, pid}, _from, state), do: {:reply, :ok, %{state | focus: pid}}

  @impl true
  def handle_info({:pos_input, _event} = msg, %{focus: pid} = state) when is_pid(pid) do
    send(pid, msg)
    {:noreply, state}
  end

  def handle_info({:pos_input, _}, state), do: {:noreply, state}
end
