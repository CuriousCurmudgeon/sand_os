defmodule SandOS.MusicTest do
  use ExUnit.Case, async: true

  alias SandOS.Music

  defp updates(list, now \\ 100), do: Enum.reduce(list, Music.nothing(), &Music.update(&2, &1, now))

  test "a track, as the phone tells it" do
    info =
      updates([<<2, 0, 0, "Nina">>, <<2, 1, 0, "Live">>, <<2, 2, 0, "Sinnerman">>, <<2, 3, 0, "622.500">>, <<0, 2, 0, "0.45">>])

    assert %{artist: "Nina", album: "Live", title: "Sinnerman", duration: 622, volume: 45} = info
  end

  test "time goes on while it plays, up to the end" do
    playing = updates([<<2, 3, 0, "60.0">>, <<0, 1, 0, "1,1.0,12.7">>])
    assert Music.elapsed(playing, 100) == 12
    assert Music.elapsed(playing, 110) == 22
    assert Music.elapsed(playing, 1000) == 60

    paused = updates([<<0, 1, 0, "0,0.0,12.7">>])
    assert Music.elapsed(paused, 1000) == 12
  end

  test "odd values do no harm" do
    assert updates([<<0, 1, 0, "1,1,00,3,5">>]) == Music.nothing()
    assert %{playing: false, elapsed: 0} = updates([<<0, 1, 0, ",,">>])
    assert %{volume: 100, duration: 0} = updates([<<0, 2, 0, "1">>, <<2, 3, 0, "">>])
    assert updates([<<9, 9, 9>>, <<>>]) == Music.nothing()
    assert Music.decimal("0.5", 100) == 50
  end

  test "times read as minutes and seconds" do
    assert SandOS.Music.App.time(0) == "0:00"
    assert SandOS.Music.App.time(185) == "3:05"
  end

  test "up and down skip when pressed, and turn the volume when held" do
    alias SandOS.Music.App
    Process.register(self(), SandOS.Music)
    s = %{info: Music.nothing(), held: nil, ticking: false}

    {:ok, s} = App.handle_input({:button, :down, :pressed}, s)
    refute_received {:"$gen_cast", _}
    {:ok, s} = App.handle_input({:button, :down, :released}, s)
    assert_received {:"$gen_cast", {:command, 3}}
    refute_receive {:hold, _}, 600

    {:ok, s} = App.handle_input({:button, :up, :pressed}, s)
    assert_receive {:hold, :up}, 3000
    {:ok, s} = App.handle_info({:hold, :up}, s)
    assert_received {:"$gen_cast", {:command, 5}}
    assert_receive {:hold, :up}, 3000
    {:ok, s} = App.handle_info({:hold, :up}, s)
    assert_received {:"$gen_cast", {:command, 5}}

    # Let go: it neither goes on nor skips.
    {:ok, %{held: nil}} = App.handle_input({:button, :up, :released}, s)
    refute_receive {:hold, :up}, 400
    refute_received {:"$gen_cast", _}
  end
end
