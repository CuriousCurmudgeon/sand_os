defmodule KeepCheck do
  @moduledoc """
  Checks in the emulator what outlasts a restart: restarts right after a pin, a
  notification and an alarm's time came, with damaged data in flash, and again
  while reminders wait behind the ringing alarm. Run by tools/keep-check.sh.
  """

  alias SandOS.{Notify, Storage, Timeline}

  @compile {:no_warn_undefined, :sandos_storage}

  def start do
    spawn(&check/0)
    SandOS.run(watchface: SandOS.Fallback, apps: [])
  end

  defp check do
    boot = Storage.get(:boot, 1)
    Storage.put(:boot, boot + 1)
    # The alarms are looked at 3 s after a start.
    Process.sleep(if boot == 1, do: 2000, else: 4500)
    boot(boot)
  catch
    kind, reason ->
      IO.inspect({kind, reason})
      IO.puts("keep_check: FAIL")
  end

  defp boot(1) do
    now = :erlang.system_time(:second)
    minute = SandOS.Alarm.minutes(SandOS.Time.now())
    at = rem(minute - 2, 1440)
    Storage.put({:alarm, :list}, [{1, {div(at, 60), rem(at, 60)}, :daily, true}])
    Storage.put({:alarm, :seen}, minute - 5)
    Storage.put(:posted, now)

    # Not a term, and a file cut short.
    :ok = :sandos_storage.put(:erlang.term_to_binary({:setting, :clock}), "damaged")
    :ok = :sandos_storage.write_file("sandos-app-prefs", <<131, 104, 2, 97, 1, 116, 0, 0, 0, 9>>)

    :ok = Timeline.insert(item(:pin, "pin", now + 3600))
    :ok = Timeline.insert(item(:reminder, "first", now - 60))

    :ok =
      Notify.insert(
        %{id: {:ancs, make_ref(), <<1::32>>}, timestamp: now, attributes: %{title: "Alice"}, actions: [], offers: []},
        :quiet
      )

    SandOS.Restart.restart()
  end

  defp boot(2) do
    expect("the pin is there", titles() == ["pin"])
    expect("the notification is there", for(i <- Notify.list(), do: i.attributes.title) == ["Alice"])
    expect("and when it was posted", Notify.newest() == Storage.get(:posted))
    expect("the alarm of the time in between rings", alarm?())
    expect("damaged data is left out", SandOS.Settings.get(:clock) != nil and Notify.Prefs.of("x") == nil)

    # Behind the alarm, one after the other.
    tick()
    :ok = Timeline.insert(item(:reminder, "second", :erlang.system_time(:second) - 1))
    tick()
    SandOS.Restart.restart()
  end

  defp boot(3) do
    expect("the alarm goes on", alarm?())
    tick()
    first = Timeline.due()
    Timeline.done(first)
    second = Timeline.due()
    Timeline.done(second)
    expect("both reminders still wait", Enum.sort([first.title, second.title]) == ["first", "second"])
    SandOS.Alarm.dismiss()
    Process.sleep(500)
    SandOS.Restart.restart()
  end

  defp boot(4) do
    expect("the alarm is over", not alarm?())
    tick()
    expect("the reminders are done with", Timeline.due() == nil)
    failed = Storage.get(:failed, 0)
    IO.puts("keep_check: #{if failed == 0, do: "PASS", else: "FAIL"}")
  end

  defp expect(what, ok) do
    IO.puts("keep_check: #{what}: #{if ok, do: "ok", else: "FAILED"}")
    unless ok, do: Storage.put(:failed, 1)
  end

  defp alarm?, do: match?({SandOS.Alarm.Ring, _}, SandOS.Apps.front())
  defp titles, do: for(p <- elem(Timeline.pins(), 0), do: p.title)

  # As every minute.
  defp tick, do: send(Process.whereis(Timeline), {:sandos_time, :minute, SandOS.Time.now()})

  defp item(kind, title, start) do
    %{
      id: title,
      kind: kind,
      parent: "",
      start: start,
      minutes: 30,
      local?: false,
      all_day?: false,
      title: title,
      subtitle: nil,
      location: nil,
      body: nil,
      calendar: nil
    }
  end
end
