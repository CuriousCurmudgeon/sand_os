defmodule SandOS.AppsTest do
  # The app manager with stand-ins for the display and the input, which say
  # who they were given to.
  use ExUnit.Case, async: false

  defmodule Stand do
    use GenServer
    def start_link({name, test}),
      do: GenServer.start_link(__MODULE__, {name, test}, name: name)
    def child_spec({name, _} = arg), do: %{id: name, start: {__MODULE__, :start_link, [arg]}}
    def init(state), do: {:ok, state}

    def handle_call({_, pid}, _from, {name, test}) do
      send(test, {name, pid})
      {:reply, :ok, {name, test}}
    end

    def handle_cast(_, state), do: {:noreply, state}
  end

  for {name, opts} <- [
        Face: [type: :watchface],
        One: [],
        Two: [],
        Message: [popup: 1],
        Reminder: [popup: 1],
        Alarm: [popup: 3]
      ] do
    body =
      quote do
        use SandOS.App, unquote(opts)
        def init(_), do: {:ok, 0}
        def handle_info(:crash, _), do: exit(:crash)
        def handle_info(:count, n), do: {:ok, n + 1}

        def handle_info({:ask, from}, n) do
          send(from, {:count, n})
          {:ok, n}
        end

        def render(_), do: []
      end

    Module.create(Module.concat(__MODULE__, name), body, Macro.Env.location(__ENV__))
  end

  alias __MODULE__.{Alarm, Face, Message, One, Reminder, Two}
  alias SandOS.Apps

  setup do
    SandOS.Keep.new()
    start_supervised!({Stand, {SandOS.Display, self()}})
    start_supervised!({Stand, {SandOS.Input, self()}})
    start_supervised!({Apps, watchface: Face, apps: [One, Two]})
    :ok
  end

  defp front do
    {module, pid} = Apps.front()
    assert last(SandOS.Display) == pid
    # A watchface's buttons are the manager's.
    assert last(SandOS.Input) == if(module == Face, do: Process.whereis(Apps), else: pid)
    module
  end

  # Who `name` was given to last; asked again it stays the same.
  defp last(name, pid \\ nil) do
    receive do
      {^name, new} -> last(name, new)
    after
      0 ->
        pid = pid || Process.get(name)
        Process.put(name, pid)
        pid
    end
  end

  defp back do
    {_, pid} = Apps.front()
    ref = Process.monitor(pid)
    send(pid, {:sandos_input, {:button, :back, :pressed}})
    assert_receive {:DOWN, ^ref, _, _, _}
  end

  test "a popup gives back the app it came over, as it was" do
    :ok = Apps.open(One)
    {One, app} = Apps.front()
    send(app, :count)
    :ok = Apps.open(Message)
    assert front() == Message
    send(app, :count)
    back()
    assert front() == One
    assert {One, ^app} = Apps.front()
    send(app, {:ask, self()})
    assert_receive {:count, 2}
    back()
    assert front() == Face
  end

  test "a popup over the watchface" do
    :ok = Apps.open(Message)
    assert front() == Message
    back()
    assert front() == Face
  end

  test "the more important popup is in front, the other waits" do
    :ok = Apps.open(Alarm)
    :ok = Apps.open(Message)
    assert front() == Alarm
    :ok = Apps.open(Reminder)
    assert front() == Alarm
    back()
    assert front() == Reminder
    back()
    assert front() == Message
    back()
    assert front() == Face
  end

  test "a kind of popup is up once, the newest" do
    :ok = Apps.open(Message)
    {_, old} = Apps.front()
    :ok = Apps.open(Reminder)
    :ok = Apps.open(Message)
    assert front() == Message
    refute Process.alive?(old)
    back()
    assert front() == Reminder
    back()
    assert front() == Face
  end

  test "an app opened under a popup waits for it" do
    :ok = Apps.open(One)
    :ok = Apps.open(Message)
    :ok = Apps.open(Two)
    assert front() == Message
    back()
    assert front() == Two
  end

  @tag :capture_log
  test "crashes: of a popup, of the app and the watchface under one" do
    for {crash, left} <- [{Message, One}, {One, Message}, {Face, Message}] do
      :ok = Apps.open(One)
      :ok = Apps.open(Message)
      state = :sys.get_state(Apps)
      {_, {Message, popup, _}} = hd(state.popups)
      pid = %{Message => popup, One => elem(state.app, 1), Face => elem(state.face, 1)}[crash]
      ref = Process.monitor(pid)
      send(pid, :crash)
      assert_receive {:DOWN, ^ref, _, _, _}
      assert front() == left
    end
  end
end
