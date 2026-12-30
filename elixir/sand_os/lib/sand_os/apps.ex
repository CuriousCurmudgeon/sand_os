defmodule SandOS.Apps do
  @moduledoc """
  The app manager: one watchface, at most one app in front of it, and popups
  over both.

  The process in front owns the display and, for apps, the input. With the
  watchface in front the manager keeps the input itself (watchfaces get no
  buttons): select opens the launcher, the others what the user chose
  (`SandOS.QuickLaunch`). Back closes the app in front.

  A popup (`use SandOS.App, popup: priority`) leaves the app under it running,
  unseen and without input, and gives the screen back when it closes. Popups
  queue by priority: one that comes while a more important one is up waits
  under it. Each kind is up once, the newest replacing the one before.

  Options: `watchface` (the default), `watchfaces` (those to choose from)
  and `apps`. The chosen watchface is kept in `SandOS.Storage`.

  Apps are not linked to the manager: a crashing app is logged and the
  watchface comes back. A crashing watchface is restarted, up to
  #{5} times a minute, then the built-in fallback is used.
  """
  use GenServer

  @max_watchface_restarts 5
  @hold_ms 500

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Opens an app module, in front unless a popup is up."
  def open(module), do: GenServer.call(__MODULE__, {:open, module})

  @doc "Like `open/1`, for apps, which cannot call the manager that runs them."
  def open_async(module), do: GenServer.cast(__MODULE__, {:open, module})

  @doc "What is in front: `{module, pid}`."
  def front, do: GenServer.call(__MODULE__, :front)

  def apps, do: GenServer.call(__MODULE__, :apps)
  def watchfaces, do: GenServer.call(__MODULE__, :watchfaces)
  def watchface, do: GenServer.call(__MODULE__, :watchface)

  @doc "Adds an installed app to the launcher, or a watchface to those to choose from."
  def add(module), do: GenServer.cast(__MODULE__, {:add, module})

  @doc "Shows `module` as the watchface from now on, across reboots too."
  def set_watchface_async(module), do: GenServer.cast(__MODULE__, {:set_watchface, module})

  @doc """
  With `true`, closes what is open and shows only the time
  (`SandOS.Power.LowFace`), until called with `false`.
  """
  def set_low_power_async(low?), do: GenServer.cast(__MODULE__, {:low_power, low?})

  @doc "The app a button opens from the watchface from now on; see `SandOS.QuickLaunch`."
  def set_quick_launch_async(slot, module), do: GenServer.cast(__MODULE__, {:set_quick_launch, slot, module})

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
      # {priority, {module, pid, ref}}, the one in front first.
      popups: [],
      low_power: SandOS.Keep.get(:low_power, false),
      face_restarts: [],
      quick_launch: SandOS.QuickLaunch.load(),
      # The button that may be held: {button, timer}.
      waiting: nil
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

  def handle_cast({:low_power, low?}, %{low_power: low?} = state), do: {:noreply, state}

  def handle_cast({:low_power, low?}, state) do
    SandOS.Keep.put(:low_power, low?)
    state = state |> close_app() |> stop_face()

    # An alarm that rings goes on.
    state =
      Enum.reduce(if(low?, do: state.popups, else: []), state, fn {_, {m, _, _}}, state ->
        if SandOS.App.low_power?(m), do: state, else: close_popup(state, m)
      end)

    {:noreply, start_face(%{state | low_power: low?})}
  end

  def handle_cast({:set_quick_launch, slot, module}, state) do
    chosen = SandOS.QuickLaunch.choose(state.quick_launch, slot, module)
    :ok = SandOS.QuickLaunch.save(chosen)
    {:noreply, %{state | quick_launch: chosen}}
  end

  # Buttons on the watchface.
  @impl true
  def handle_info({:sandos_input, {:button, button, :pressed}}, %{app: nil} = state) do
    state = stop_waiting(state)

    case SandOS.QuickLaunch.pressed(button, state.quick_launch) do
      :wait -> {:noreply, %{state | waiting: {button, :erlang.send_after(@hold_ms, self(), {:held, button})}}}
      action -> {:noreply, launch(action, state)}
    end
  end

  def handle_info({:sandos_input, {:button, button, :released}}, %{app: nil, waiting: {waiting, _}} = state) do
    action = SandOS.QuickLaunch.released(button, waiting, state.quick_launch)
    {:noreply, launch(action, if(button == waiting, do: stop_waiting(state), else: state))}
  end

  def handle_info({:held, button}, %{app: nil, waiting: {button, _}} = state),
    do: {:noreply, launch(SandOS.QuickLaunch.held(button, state.quick_launch), stop_waiting(state))}

  def handle_info({:sandos_input, _}, state), do: {:noreply, state}

  def handle_info({:sandos_app_closed, pid}, %{app: {_, pid, _}} = state),
    do: {:noreply, state |> close_app() |> show_front()}

  def handle_info({:sandos_app_closed, pid}, state) do
    case Enum.find(state.popups, fn {_, {_, p, _}} -> p == pid end) do
      {_, {module, _, _}} -> {:noreply, state |> close_popup(module) |> show_front()}
      nil -> {:noreply, state}
    end
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{app: {m, _, ref}} = state) do
    IO.puts("sandos: app #{inspect(m)} crashed: #{inspect(reason)}")
    {:noreply, show_front(%{state | app: nil})}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{face: {m, _, ref}} = state) do
    IO.puts("sandos: watchface #{inspect(m)} crashed: #{inspect(reason)}")
    {:noreply, restart_face(state)}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    case Enum.split_with(state.popups, fn {_, {_, _, r}} -> r == ref end) do
      {[{_, {m, _, _}}], popups} ->
        IO.puts("sandos: popup #{inspect(m)} crashed: #{inspect(reason)}")
        {:noreply, show_front(%{state | popups: popups})}

      {[], _} ->
        {:noreply, state}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  # ---

  defp launch({:open, module}, state) do
    # It may have been chosen in another firmware.
    if module == SandOS.Launcher or module in state.apps, do: open_app(state, module), else: state
  end

  defp launch(nil, state), do: state

  defp stop_waiting(%{waiting: nil} = state), do: state

  defp stop_waiting(%{waiting: {_, timer}} = state) do
    :erlang.cancel_timer(timer)
    %{state | waiting: nil}
  end

  defp start_face(state) do
    module = if state.low_power, do: SandOS.Power.LowFace, else: state.watchface
    {:ok, pid} = SandOS.App.Server.start(module, [], self())
    ref = Process.monitor(pid)
    show_front(%{state | face: {module, pid, ref}})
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
    if state.low_power and not SandOS.App.low_power?(module),
      do: state,
      else: start_app(stop_waiting(state), module)
  end

  defp start_app(state, module) do
    priority = SandOS.App.popup(module)
    state = if priority, do: close_popup(state, module), else: close_app(state)

    case SandOS.App.Server.start(module, app_arg(state, module), self()) do
      {:ok, pid} ->
        running = {module, pid, Process.monitor(pid)}

        if priority,
          do: show_front(%{state | popups: add_popup({priority, running}, state.popups)}),
          else: show_front(%{state | app: running})

      {:error, reason} ->
        IO.puts("sandos: cannot start #{inspect(module)}: #{inspect(reason)}")
        show_front(state)
    end
  end

  @doc false
  # In front of those as important, behind those more important.
  def add_popup({priority, _} = popup, popups) do
    {above, below} = Enum.split_with(popups, fn {p, _} -> p > priority end)
    above ++ [popup | below]
  end

  defp app_arg(state, SandOS.Launcher), do: %{apps: state.apps}

  defp app_arg(state, SandOS.Watchfaces),
    do: %{watchfaces: state.watchfaces, watchface: state.watchface}

  defp app_arg(state, SandOS.QuickLaunch.App), do: %{apps: state.apps, quick_launch: state.quick_launch}

  defp app_arg(_state, _module), do: []

  defp close_app(%{app: nil} = state), do: state

  defp close_app(%{app: running} = state) do
    stop(running)
    %{state | app: nil}
  end

  defp close_popup(state, module) do
    {closing, popups} = Enum.split_with(state.popups, fn {_, {m, _, _}} -> m == module end)
    for {_, running} <- closing, do: stop(running)
    %{state | popups: popups}
  end

  defp stop({_, pid, ref}) do
    Process.demonitor(ref, [:flush])
    GenServer.stop(pid)
  end

  defp show_front(%{popups: [], app: nil, face: nil} = state), do: state

  defp show_front(state) do
    {_, pid} = front_of(state)
    # The watchface gets no input: it is ours.
    to_front(pid, if(state.popups == [] and state.app == nil, do: self(), else: pid))
    state
  end

  defp to_front(display_owner, input_focus) do
    :ok = SandOS.Display.set_owner(display_owner)
    :ok = SandOS.Input.set_focus(input_focus)
    send(display_owner, :sandos_redraw)
  end

  defp add_new(list, m), do: if(m in list, do: list, else: list ++ [m])

  defp front_of(%{popups: [{_, {m, pid, _}} | _]}), do: {m, pid}
  defp front_of(%{app: {m, pid, _}}), do: {m, pid}
  defp front_of(%{face: {m, pid, _}}), do: {m, pid}
end
