defmodule SandOS.App do
  @moduledoc """
  A watchface or an app.

      defmodule Clock.Digital do
        use SandOS.App, type: :watchface, name: "Digital"

        def init(_arg) do
          SandOS.Time.subscribe(:minute)
          {:ok, %{time: SandOS.Time.now()}}
        end

        def handle_info({:sandos_time, :minute, time}, state), do: {:ok, %{state | time: time}}

        def render(state), do: [{:fill, SandOS.UI.Color.black()}, ...]
      end

  `render/1` is a pure function of the state returning canvas commands
  (see `SandOS.Display`); the app is redrawn after every callback that
  returns a new state. Apps (not watchfaces) get `handle_input/2` for
  buttons and touch; the back button closes them. A finger comes as it moves
  (`{:touch, ...}`) and as what it means: `{:tap, x, y}`, `{:scroll, :up | :down}`
  and `{:swipe, :left | :right}` (`SandOS.UI.Touch`). A swipe to the right is
  Back, unless the app has `swipe_back: false`.

  Each app runs in its own process under `SandOS.Apps`: when it crashes, the
  watch goes back to the watchface and carries on. Its heap is limited to
  `heap_kib` (default 64 KiB): an app that grows past it dies of
  `out_of_memory` instead of starving the system.

  `popup: priority` makes a screen that comes up by itself, over whatever is
  open, which is there again once it closes. Of several popups the one with
  the highest priority is in front, the newest of equals. Ours: notifications
  1, pairing 2, calls 3, alarms 4.

  `icon: name` is its picture in the launcher, one of `SandOS.UI.Icon`'s or a
  binary of its own.

  While it is open, it is also redrawn when what the status bar shows changes.

  With the battery almost empty nothing opens, except with `low_power: true`:
  for alarms.
  """

  @type state :: term()
  @type command :: tuple()

  @callback init(arg :: term()) :: {:ok, state}
  @callback render(state) :: [command]
  @callback handle_input(event :: tuple(), state) :: {:ok, state} | {:close, state}
  @callback handle_info(msg :: term(), state) :: {:ok, state}
  @doc "Back, for an app with screens of its own. Without it, Back closes the app."
  @callback handle_back(state) :: {:ok, state} | :close

  @optional_callbacks handle_input: 2, handle_info: 2, handle_back: 1

  defmacro __using__(opts) do
    type = Keyword.get(opts, :type, :app)
    name = Keyword.get(opts, :name)
    heap_kib = Keyword.get(opts, :heap_kib, 64)
    popup = Keyword.get(opts, :popup)
    low_power = Keyword.get(opts, :low_power, false)
    swipe_back = Keyword.get(opts, :swipe_back, true)
    icon = Keyword.get(opts, :icon, :app)

    quote do
      @behaviour SandOS.App
      def __sandos_app__,
        do: %{
          type: unquote(type),
          name: unquote(name) || inspect(__MODULE__),
          heap_kib: unquote(heap_kib),
          popup: unquote(popup),
          low_power: unquote(low_power),
          swipe_back: unquote(swipe_back),
          icon: unquote(icon)
        }
    end
  end

  def type(module), do: module.__sandos_app__().type
  def name(module), do: module.__sandos_app__().name
  def heap_kib(module), do: module.__sandos_app__().heap_kib

  # Installed packs may be older than this key.
  def icon(module), do: Map.get(module.__sandos_app__(), :icon, :app)

  @doc "The priority of a popup, nil for anything else."
  # Installed packs may be older than this key.
  def popup(module), do: Map.get(module.__sandos_app__(), :popup)

  @doc "Whether it opens even with the battery almost empty."
  def low_power?(module), do: Map.get(module.__sandos_app__(), :low_power, false)

  # Installed packs may be older than this key.
  def swipe_back?(module), do: Map.get(module.__sandos_app__(), :swipe_back, true)
end
