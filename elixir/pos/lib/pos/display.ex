defmodule Pos.Display do
  @moduledoc """
  Owns the canvas. Only the owner (the app in front, set by `Pos.Apps`)
  may draw. A frame is a list of canvas commands (see
  `firmware/bindings/pos_display.c`): it is rendered at once, and the
  changed rows are flushed to the panel; frames that arrive while a flush
  is in progress are drawn and flushed together when it completes.
  """
  use GenServer

  @compile {:no_warn_undefined, :pos_display}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "Width and height in pixels."
  def size, do: :pos_display.info()

  @doc "Draws a frame, if the caller owns the display."
  def draw(commands), do: GenServer.cast(__MODULE__, {:draw, self(), commands})

  @doc "Gives the display to `pid`."
  def set_owner(pid), do: GenServer.call(__MODULE__, {:set_owner, pid})

  defdelegate text_width(text, font), to: :pos_display
  defdelegate font_height(font), to: :pos_display

  @impl true
  def init(_), do: {:ok, %{owner: nil, flushing: false, pending: false, frames: 0}}

  @impl true
  def handle_cast({:draw, pid, commands}, %{owner: pid} = state) do
    :ok = :pos_display.render(commands)
    {:noreply, flush(%{state | frames: state.frames + 1})}
  end

  def handle_cast({:draw, _pid, _commands}, state), do: {:noreply, state}

  @impl true
  def handle_call({:set_owner, pid}, _from, state), do: {:reply, :ok, %{state | owner: pid}}

  @impl true
  def handle_info({:pos_display, :flushed}, state) do
    state = %{state | flushing: false}
    {:noreply, if(state.pending, do: flush(%{state | pending: false}), else: state)}
  end

  defp flush(%{flushing: true} = state), do: %{state | pending: true}

  defp flush(state) do
    case :pos_display.flush() do
      :ok -> %{state | flushing: true}
      :nothing -> state
      :busy -> %{state | pending: true}
      {:error, errno} ->
        IO.puts("pos: display flush failed (#{errno})")
        state
    end
  end
end
