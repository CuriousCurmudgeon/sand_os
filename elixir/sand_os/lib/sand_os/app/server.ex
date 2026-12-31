defmodule SandOS.App.Server do
  @moduledoc false
  # Runs one SandOS.App module in its own process.
  use GenServer

  alias SandOS.UI.Touch

  def start(module, arg, apps), do: GenServer.start(__MODULE__, {module, arg, apps})

  @impl true
  def init({module, arg, apps}) do
    # For SandOS.CrashLog.
    Process.put(:sandos_app, module)
    words = div(SandOS.App.heap_kib(module) * 1024, :erlang.system_info(:wordsize))
    :erlang.process_flag(:max_heap_size, words)
    ref = Process.monitor(apps)
    # Popups and watchfaces have no status bar.
    if SandOS.App.type(module) == :app and SandOS.App.popup(module) == nil, do: SandOS.Status.subscribe()
    {:ok, app_state} = module.init(arg)
    {:ok, %{module: module, app: app_state, apps: apps, apps_ref: ref, touch: Touch.new()}}
  end

  @impl true
  def handle_info(:sandos_redraw, state) do
    draw(state)
    {:noreply, state}
  end

  # The app manager crashed: the new one starts its own watchface.
  def handle_info({:DOWN, ref, :process, _, _}, %{apps_ref: ref} = state), do: {:stop, :normal, state}

  # Back closes the app, unless it has screens of its own to go back
  # through: handle_back/1 returns {:ok, state} or :close.
  def handle_info({:sandos_input, {:button, :back, :pressed}}, %{module: m} = state) do
    if function_exported?(m, :handle_back, 1) do
      case m.handle_back(state.app) do
        :close ->
          send(state.apps, {:sandos_app_closed, self()})
          {:noreply, state}

        other ->
          after_callback(other, state)
      end
    else
      send(state.apps, {:sandos_app_closed, self()})
      {:noreply, state}
    end
  end

  # A finger: as it is, then what it adds up to.
  def handle_info({:sandos_input, event}, state) when elem(event, 0) in [:touch, :gesture] do
    {meant, touch} = Touch.event(event, state.touch)
    if meant != [], do: SandOS.Power.light_on()
    for e <- meant, do: send(self(), {:sandos_input, meaning(e, state.module)})
    input(event, %{state | touch: touch})
  end

  def handle_info({:sandos_input, event}, state), do: input(event, state)

  def handle_info(msg, %{module: m} = state) do
    if function_exported?(m, :handle_info, 2) do
      m.handle_info(msg, state.app) |> after_callback(state)
    else
      {:noreply, state}
    end
  end

  defp meaning({:swipe, :right} = swipe, module),
    do: if(SandOS.App.swipe_back?(module), do: {:button, :back, :pressed}, else: swipe)

  defp meaning(event, _module), do: event

  defp input(event, %{module: m} = state) do
    if function_exported?(m, :handle_input, 2) do
      m.handle_input(event, state.app) |> after_callback(state)
    else
      {:noreply, state}
    end
  end

  defp after_callback({:ok, app}, state) do
    state = %{state | app: app}
    draw(state)
    {:noreply, state}
  end

  defp after_callback({:close, app}, state) do
    send(state.apps, {:sandos_app_closed, self()})
    {:noreply, %{state | app: app}}
  end

  # SandOS.Display ignores frames from apps that are not in front.
  defp draw(state), do: SandOS.Display.draw(state.module.render(state.app))
end
