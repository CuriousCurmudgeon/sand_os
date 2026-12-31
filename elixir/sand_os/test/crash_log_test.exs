defmodule SandOS.CrashLogTest do
  use ExUnit.Case, async: true
  alias SandOS.CrashLog

  test "an app's crash: which app, what kind, and where, without the plumbing" do
    stack = [
      {Face, :pad, 2, [file: ~c"lib/face.ex", line: 12]},
      {Face, :render, 1, []},
      {SandOS.App.Server, :draw, 1, [line: 9]},
      {:gen_server, :loop, 2, []}
    ]

    assert CrashLog.process(Face, :exit, :badmatch, stack) ==
             %{what: "Face", reason: ":badmatch", where: [{"Face", "pad/2 line 12"}, {"Face", "render/1"}]}
  end

  test "a service has a name, and arguments are only counted" do
    stack = [{SandOS.Music, :handle_info, [{:title, "secret"}, %{}], []}]
    crash = CrashLog.process(SandOS.Music, :error, :function_clause, stack)
    assert crash == %{what: "SandOS.Music", reason: ":function_clause", where: [{"SandOS.Music", "handle_info/2"}]}
    assert CrashLog.process(SandOS.Music, :exit, :noproc, []).reason == ":noproc"
  end

  test "no stack trace, or only plumbing in it" do
    assert %{what: "a process", where: []} = CrashLog.process(:undefined, :error, :out_of_memory, :out_of_memory)

    assert %{where: [{"SandOS.App.Server", "init/1"}]} =
             CrashLog.process(:undefined, :error, :badmatch, [{SandOS.App.Server, :init, 1, []}])
  end

  test "stopping is not crashing" do
    assert CrashLog.process(SandOS.Music, :exit, :shutdown, []) == nil
    assert CrashLog.firmware(:undefined) == nil
  end

  test "the firmware's" do
    assert CrashLog.firmware({1, 1, 0x79754, 0}) ==
             %{what: "Firmware", reason: "memory fault", where: [{"", "0x79754"}]}

    assert CrashLog.firmware({6, 0, 0, 0}).where == []
    assert %{reason: "abort", build: "abc1234-slot1"} = CrashLog.firmware({3, 0, 2, 0, "abc1234-slot1"})
    refute is_map_key(CrashLog.firmware({3, 0, 2, 0}), :build)
  end

  test "the latest first, the same one again only counted, eight at most" do
    crash = fn what, time -> %{what: what, reason: "r", where: [], build: "b", time: time} end
    crashes = CrashLog.add(crash.("a", 2), CrashLog.add(crash.("a", 1), []))
    assert [%{what: "a", n: 0, count: 2, time: 2}] = crashes
    many = Enum.reduce(1..10, crashes, fn i, acc -> CrashLog.add(crash.("c#{i}", i), acc) end)
    assert length(many) == 8
    assert %{what: "c10", n: 10, count: 1} = hd(many)
    assert Enum.filter(1..9, &CrashLog.store?/1) == [1, 2, 4, 8]
  end
end
