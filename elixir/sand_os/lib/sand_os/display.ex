defmodule SandOS.Display do
  @moduledoc """
  Owns the canvas. Only the owner (the app in front, set by `SandOS.Apps`)
  may draw. A frame is a list of canvas commands (see
  `firmware/bindings/sandos_display.c`): it is rendered at once, and the
  changed rows are flushed to the panel. The framebuffer is not to be drawn
  in during a flush, so frames that arrive meanwhile wait, and are drawn and
  flushed together when it completes. A frame that starts by filling the
  screen replaces those waiting.
  """
  use GenServer

  @compile {:no_warn_undefined, :sandos_display}

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "Width and height in pixels."
  def size, do: :sandos_display.info()

  @doc "Draws a frame, if the caller owns the display."
  def draw(commands), do: GenServer.cast(__MODULE__, {:draw, self(), commands})

  @doc "Gives the display to `pid`."
  def set_owner(pid), do: GenServer.call(__MODULE__, {:set_owner, pid})

  defdelegate text_width(text, font), to: :sandos_display
  defdelegate font_height(font), to: :sandos_display

  @impl true
  def init(_), do: {:ok, %{owner: nil, flushing: false, waiting: [], frames: 0}}

  @impl true
  def handle_cast({:draw, pid, commands}, %{owner: pid} = state) do
    state = %{state | waiting: wait(commands, state.waiting), frames: state.frames + 1}
    {:noreply, if(state.flushing, do: state, else: show(state))}
  end

  def handle_cast({:draw, _pid, _commands}, state), do: {:noreply, state}

  @impl true
  def handle_call({:set_owner, pid}, _from, state), do: {:reply, :ok, %{state | owner: pid}}

  @impl true
  def handle_info({:sandos_display, :flushed}, state) do
    {:noreply, show(%{state | flushing: false})}
  end

  # Frames waiting, the latest first.
  defp wait([{:fill, _} | _] = commands, _waiting), do: [commands]
  defp wait(commands, waiting), do: [commands | waiting]

  defp show(%{waiting: []} = state), do: state

  defp show(state) do
    for commands <- Enum.reverse(state.waiting), do: :ok = :sandos_display.render(commands)
    state = %{state | waiting: []}

    case :sandos_display.flush() do
      :ok ->
        %{state | flushing: true}

      :nothing ->
        state

      {:error, errno} ->
        IO.puts("sandos: display flush failed (#{errno})")
        state
    end
  end
end
