defmodule SandOS.Apps do
  @moduledoc """
  The app manager: one watchface, at most one app in front of it.

  The process in front owns the display and, for apps, the input. With the
  watchface in front the manager keeps the input itself (watchfaces get no
  buttons): select opens the launcher. Back closes the app in front.

  Options: `watchface` (the default), `watchfaces` (those to choose from)
  and `apps`. The chosen watchface is kept in `SandOS.Storage`.

  Apps are not linked to the manager: a crashing app is logged and the
  watchface comes back. A crashing watchface is restarted, up to
  #{5} times a minute, then the built-in fallback is used.
  """
  use GenServer

  @max_watchface_restarts 5

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Opens an app module in front."
  def open(module), do: GenServer.call(__MODULE__, {:open, module})

  @doc "Like `open/1`, for apps, which cannot call the manager that runs them."
  def open_async(module), do: GenServer.cast(__MODULE__, {:open, module})

  @doc "What is in front: `{module, pid}`."
  def front, do: GenServer.call(__MODULE__, :front)

  def apps, do: GenServer.call(__MODULE__, :apps)
  def watchfaces, do: GenServer.call(__MODULE__, :watchfaces)
  def watchface, do: GenServer.call(__MODULE__, :watchface)

  @doc "Adds an installed app or watchface to the launcher."
  def add(module), do: GenServer.cast(__MODULE__, {:add, module})

  @doc "Shows `module` as the watchface from now on, across reboots too."
  def set_watchface_async(module), do: GenServer.cast(__MODULE__, {:set_watchface, module})

  @impl true
  def init(opts) do
    installed = SandOS.Installer.load_installed()
    faces = Keyword.get(opts, :watchfaces, [Keyword.fetch!(opts, :watchface)])
    faces = faces ++ for(m <- installed, SandOS.App.type(m) == :watchface, do: m)
    chosen = SandOS.Storage.get({:sand_os, :watchface})
    face = if chosen in faces, do: chosen, else: Keyword.fetch!(opts, :watchface)

    state = %{
      watchface: face,
      watchfaces: faces,
      apps: Keyword.get(opts, :apps, []) ++ for(m <- installed, SandOS.App.type(m) != :watchface, do: m),
      face: nil,
      app: nil,
      face_restarts: []
    }

    {:ok, start_face(state)}
  end

  @impl true
  def handle_call({:open, module}, _from, state), do: {:reply, :ok, open_app(state, module)}
  def handle_call(:front, _from, state), do: {:reply, front_of(state), state}
  def handle_call(:apps, _from, state), do: {:reply, state.apps, state}
  def handle_call(:watchfaces, _from, state), do: {:reply, state.watchfaces, state}
  def handle_call(:watchface, _from, state), do: {:reply, state.watchface, state}

  @impl true
  def handle_cast({:open, module}, state), do: {:noreply, open_app(state, module)}

  def handle_cast({:add, module}, state) do
    state =
      if SandOS.App.type(module) == :watchface,
        do: %{state | watchfaces: add_new(state.watchfaces, module)},
        else: %{state | apps: add_new(state.apps, module)}

    {:noreply, state}
  end

  def handle_cast({:set_watchface, module}, state) do
    :ok = SandOS.Storage.put({:sand_os, :watchface}, module)
    state = close_app(state)
    state = stop_face(state)
    {:noreply, start_face(%{state | watchface: module, face_restarts: []})}
  end

  @impl true
  def handle_info({:sandos_input, {:button, :select, :pressed}}, %{app: nil} = state),
    do: {:noreply, open_app(state, SandOS.Launcher)}

  def handle_info({:sandos_input, _}, state), do: {:noreply, state}

  def handle_info({:sandos_app_closed, pid}, %{app: {_, pid, ref}} = state) do
    Process.demonitor(ref, [:flush])
    GenServer.stop(pid)
    {:noreply, bring_face_to_front(%{state | app: nil})}
  end

  def handle_info({:sandos_app_closed, _}, state), do: {:noreply, state}

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{app: {m, _, ref}} = state) do
    IO.puts("sandos: app #{inspect(m)} crashed: #{inspect(reason)}")
    {:noreply, bring_face_to_front(%{state | app: nil})}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{face: {m, _, ref}} = state) do
    IO.puts("sandos: watchface #{inspect(m)} crashed: #{inspect(reason)}")
    {:noreply, restart_face(state)}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  # ---

  defp start_face(state) do
    {:ok, pid} = SandOS.App.Server.start(state.watchface, [], self())
    ref = Process.monitor(pid)
    bring_face_to_front(%{state | face: {state.watchface, pid, ref}})
  end

  defp stop_face(%{face: {_, pid, ref}} = state) do
    Process.demonitor(ref, [:flush])
    GenServer.stop(pid)
    %{state | face: nil}
  end

  defp stop_face(state), do: state

  defp restart_face(state) do
    now = :erlang.monotonic_time(:second)
    recent = for t <- state.face_restarts, now - t < 60, do: t

    state =
      if length(recent) >= @max_watchface_restarts do
        IO.puts("sandos: watchface keeps crashing, using the fallback")
        %{state | watchface: SandOS.Fallback, face_restarts: []}
      else
        %{state | face_restarts: [now | recent]}
      end

    start_face(%{state | face: nil})
  end

  defp open_app(state, module) do
    state = close_app(state)

    case SandOS.App.Server.start(module, app_arg(state, module), self()) do
      {:ok, pid} ->
        ref = Process.monitor(pid)
        state = %{state | app: {module, pid, ref}}
        to_front(pid, pid)
        state

      {:error, reason} ->
        IO.puts("sandos: cannot start #{inspect(module)}: #{inspect(reason)}")
        bring_face_to_front(state)
    end
  end

  defp app_arg(state, SandOS.Launcher),
    do: %{apps: state.apps, watchfaces: state.watchfaces, watchface: state.watchface}

  defp app_arg(_state, _module), do: []

  defp close_app(%{app: nil} = state), do: state

  defp close_app(%{app: {_, pid, ref}} = state) do
    Process.demonitor(ref, [:flush])
    GenServer.stop(pid)
    %{state | app: nil}
  end

  defp bring_face_to_front(%{face: {_, pid, _}} = state) do
    to_front(pid, self())
    state
  end

  defp bring_face_to_front(state), do: state

  defp to_front(display_owner, input_focus) do
    :ok = SandOS.Display.set_owner(display_owner)
    :ok = SandOS.Input.set_focus(input_focus)
    send(display_owner, :sandos_redraw)
  end

  defp add_new(list, m), do: if(m in list, do: list, else: list ++ [m])

  defp front_of(%{app: {m, pid, _}}), do: {m, pid}
  defp front_of(%{face: {m, pid, _}}), do: {m, pid}
end
