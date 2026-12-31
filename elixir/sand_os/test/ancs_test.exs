defmodule SandOS.AncsTest do
  use ExUnit.Case

  alias SandOS.Ancs
  alias SandOS.Ancs.Codec
  alias SandOS.Notify

  defp attr(id, value), do: <<id, byte_size(value)::16-little, value::binary>>

  test "events" do
    assert {:ok, %{event: :added, uid: <<7, 0, 0, 1>>, silent: false, pre_existing: true, category: :email, actions: actions}} =
             Codec.decode_event(<<0, 0b11100, 6, 1, 7, 0, 0, 1>>)

    assert actions == [:positive, :negative]

    assert {:ok, %{event: :removed, silent: true, category: :other}} =
             Codec.decode_event(<<2, 1, 99, 0, 1, 2, 3, 4>>)

    assert Codec.decode_event(<<3, 0, 0, 0, 1, 2, 3, 4>>) == :error
    assert Codec.decode_event(<<0, 0>>) == :error
  end

  test "attributes: the empty and the unknown are left out" do
    data = attr(0, "com.apple.MobileSMS") <> attr(1, "Alice") <> attr(2, "") <> attr(3, "Hé") <> attr(9, "?")
    assert Codec.decode_attributes(data) == %{app_id: "com.apple.MobileSMS", title: "Alice", body: "Hé"}
    assert Codec.decode_attributes(attr(1, "Alice") <> <<3, 9, 0, "cut">>) == %{title: "Alice"}
    assert Codec.decode_app_name(attr(0, "Messages")) == "Messages"
    assert Codec.decode_app_name(attr(0, "")) == nil
    assert Codec.decode_app_name("") == nil
  end

  test "text loses direction marks and a character cut at the end" do
    assert Codec.clean("\u2068Alice\u2069\u200E") == "Alice"
    assert Codec.clean("“Héllo” 👋") == "“Héllo” 👋"
    for cut <- 1..3, do: assert(Codec.clean("Hi 👋" |> binary_part(0, 3 + cut)) == "Hi ")
    assert Codec.clean(binary_part("é", 0, 1)) == ""
  end

  test "dates are the phone's local time" do
    utc = DateTime.to_unix(~U[2026-12-29 15:09:36Z])
    assert Codec.decode_date("20261229T100936", -5 * 3600) == utc
    assert Codec.decode_date("20261229T150936Z", 0) == utc
    for bad <- [nil, "", "2026", "20261329T100936", "2026122xT100936", "00001229T100936"],
        do: assert(Codec.decode_date(bad, 0) == nil)
  end

  test "what is new alerts, unless iOS says it is silent" do
    new = %{event: :added, pre_existing: false, silent: false}
    assert Ancs.verdict(new, nil, nil, 1000) == :alert
    assert Ancs.verdict(new, 0, 900, 100_000) == :alert
    assert Ancs.verdict(%{new | silent: true}, 1000, nil, 1000) == :quiet
    assert Ancs.verdict(%{new | event: :modified}, 1000, nil, 1000) == :known
  end

  test "what was there on connecting counts only if the watch missed it" do
    old = %{event: :added, pre_existing: true, silent: false}
    assert Ancs.verdict(old, 1000, nil, 1000) == :known
    assert Ancs.verdict(old, nil, 900, 1000) == :known
    assert Ancs.verdict(old, 800, 900, 1000) == :known
    assert Ancs.verdict(old, 950, 900, 1000) == :alert
    assert Ancs.verdict(%{old | silent: true}, 950, 900, 1000) == :quiet
    assert Ancs.verdict(old, 950, 900, 2000) == :quiet
  end

  test "the queue is bounded, keeps the newest, and has each once" do
    queue = Enum.reduce(1..20, [], fn n, q -> Ancs.enqueue(q, %{uid: <<n::32>>}) end)
    assert length(queue) == 16
    assert hd(queue).uid == <<5::32>>
    assert Ancs.enqueue(queue, %{uid: <<20::32>>}) == queue
  end

  test "a notification of an earlier connection is found again under its new uid" do
    item = %{id: {:ancs, :first, <<1>>}, timestamp: 5, attributes: %{title: "Alice"}, actions: []}
    {items, :new} = Notify.put([], item, :alert)
    again = %{item | id: {:ancs, :second, <<9>>}}
    assert Notify.put(items, again, :known) == {[again], {:changed, item.id}}

    # Twice the same in one connection are two
    twin = %{item | id: {:ancs, :first, <<2>>}}
    assert {[^twin, ^item], :new} = Notify.put(items, twin, :alert)
    assert Notify.put([], item, :known) == {[], :left_out}
  end

  test "the call screen offers what the phone does" do
    call = %{id: 1, attributes: %{title: "Mum", app: "Phone"}, category: :incoming_call, offers: [:negative]}
    assert Notify.call?(call)
    refute Notify.call?(%{id: 2, attributes: %{}})
    # Without a name: nothing to measure on the host.
    texts = fn call -> for {:text, _, _, _, t, _, _, _} <- SandOS.Notify.Call.draw(call, {200, 228}), do: t end
    assert texts.(call) == ["Phone", "Mum", "Down: decline"]
    assert "Up: answer" in texts.(%{call | offers: [:positive, :negative]})
  end

  test "the icon and colour of the app, as told by an iPhone or the Pebble app" do
    alias SandOS.Notify.Look
    alias SandOS.UI.{Color, Icon}

    look = fn attributes, category -> Look.of(%{attributes: attributes, category: category}) end
    assert look.(%{app_id: "com.apple.MobileSMS"}, :other) == {:message, Color.islamic_green()}
    assert {:mail, orange} = look.(%{app_id: "com.example.mail"}, :email)
    assert {:bell, ^orange} = Look.of(%{attributes: %{title: "Alice"}})

    sent = %{tiny_icon: <<0x80000009::little-32>>, background_color: <<Color.blue()>>}
    assert look.(sent, nil) == {:gmail, Color.blue()}
    # An icon we lack, and a colour that is clear.
    assert look.(%{tiny_icon: <<0x80000051::little-32>>, background_color: <<0>>}, nil) == {:bell, orange}

    # Each has its drawing, and is not the one for lack of another.
    names = for({_, {icon, _}} <- Look.apps(), do: icon) ++ Map.values(Look.icons())
    for icon <- names, do: assert(Icon.shape(icon) != Icon.shape(:app), "no icon #{icon}")

    assert Look.on(Color.yellow()) == Color.black()
    assert Look.on(Color.blue()) == Color.white()
  end

  test "what is kept for after a restart" do
    item = %{id: {:ancs, make_ref(), <<1>>}, timestamp: 5, attributes: %{title: "Alice"}, actions: [], offers: [:negative]}
    call = Map.merge(item, %{id: {:ancs, make_ref(), <<2>>}, category: :incoming_call})
    pebble = %{id: <<3>>, timestamp: 4, attributes: %{title: "Bob"}, actions: []}
    assert [kept, ^pebble] = Notify.to_keep([call, item, pebble])
    # The phone's own, once it connects again, takes its place.
    assert Notify.offers(kept) == []
    assert Notify.put([kept], item, :known) == {[item], {:changed, kept.id}}
  end

  test "when it came" do
    # 12 or 24 h is a setting.
    start_supervised!(%{id: SandOS.Settings, start: {SandOS.Settings, :start_link, [[]]}})
    now = 1_798_538_976
    assert SandOS.Notify.View.time(now, now, 0) == "now"
    assert SandOS.Notify.View.time(now - 300, now, 0) == "5 min"
    assert SandOS.Notify.View.time(now - 7200, now, 0) == "08:09"
    assert SandOS.Notify.View.time(now - 7200, now, -18_000) == "03:09"
    assert SandOS.Notify.View.time(now - 86_400, now, 0) == "Mon 28"
  end

  # The callbacks, called here, with a stand-in for the binding.
  @listening %{listening: true, checked: 0, silent: 0, heard: 100, lost: nil, request: nil, timer: nil, queue: [], actions: []}

  defp minutes(state, n),
    do: Enum.reduce(1..n, state, fn _, s -> Ancs.handle_info({:sandos_time, :minute, nil}, s) |> elem(1) end)

  test "an iPhone that answers is asked every 15 minutes, and left alone" do
    state = minutes(@listening, 14)
    refute_received {:get_notif, _}
    state = minutes(state, 1)
    assert_received {:get_notif, <<0xFFFFFFFF::32>>}
    {:noreply, state} = Ancs.handle_info({:sandos_ancs, :notif_attrs, 0xA2, <<0xFFFFFFFF::32>>}, state)
    assert state.request == nil
    assert state.heard > 100
    refute_received :listen_again
  end

  test "one that does not answer is asked for its notifications again" do
    state = minutes(@listening, 15)
    {:noreply, state} = Ancs.handle_info({:timeout, state.timer, :request}, state)
    assert_received :cancel
    assert_received :listen_again
    # What came since it was last heard is news.
    assert %{lost: 100, request: nil, checked: 0} = state
  end

  test "so is one that was silent for six hours" do
    answered = fn state ->
      state = minutes(state, 15)
      if state.request, do: elem(Ancs.handle_info({:sandos_ancs, :notif_attrs, 0xA2, <<0::32>>}, state), 1), else: state
    end

    state = Enum.reduce(1..23, @listening, fn _, s -> answered.(s) end)
    refute_received :listen_again
    assert %{silent: 0} = answered.(state)
    assert_received :listen_again
  end
end
