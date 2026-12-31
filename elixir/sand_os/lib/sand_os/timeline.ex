defmodule SandOS.Timeline do
  @moduledoc """
  The timeline: pins (calendar events, weather and what else the phone app puts
  there) and reminders, from BlobDB's databases for them. `SandOS.Timeline.App`
  shows the pins; a reminder pops up when it is due.

  The phone sends each once, so they are kept in a file. Pins go two days after
  they ended.

  An item is a map: `:id`, `:kind` (`:pin` or `:reminder`), `:parent` (of a
  reminder: its pin), `:start` in UTC seconds, `:minutes` long, `:local?` when
  `:start` is local time instead, `:all_day?`, `:title`, and `:subtitle`,
  `:location`, `:body` and `:calendar` (its name), which may be nil. One kept by
  an earlier version has no `:calendar`.
  """
  use GenServer

  @file_name "sandos-timeline"
  # About 20 KB, twice that when all have long descriptions, in memory and, while
  # it is written, once more.
  @max 80
  @max_body 300
  @past_s 2 * 86_400
  # A reminder that came due while the watch was off is shown up to this late.
  @late_s 3600
  # Changes come in bursts: write once they are over.
  @write_after_ms 2000
  @snooze_s 600
  # The parent of the phone app's calendar events.
  @calendar_app SandOS.Phone.AppMessage.uuid("6c6c6fc2-1912-4d25-8396-3547d1dfac5b")

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "Adds an item, or replaces the one of the same kind and id. `{:error, :full}` after #{80}."
  def insert(item), do: GenServer.call(__MODULE__, {:insert, item})

  @doc "Deletes an item; a pin's reminders go with it."
  def delete(kind, id), do: GenServer.call(__MODULE__, {:delete, kind, id})
  def clear(kind), do: GenServer.call(__MODULE__, {:clear, kind})

  @doc "The pins by time, with the local time now: `{pins, now_s, offset_s}`."
  def pins, do: GenServer.call(__MODULE__, :pins)

  @doc "The reminder that is due, or nil. It stays so until `done/1`, also over a restart."
  def due, do: GenServer.call(__MODULE__, :due)
  def done(reminder), do: GenServer.call(__MODULE__, {:done, reminder.id})
  def snooze(reminder), do: GenServer.cast(__MODULE__, {:snooze, reminder})

  # Pure helpers

  @doc "An item of a timeline item from the phone (`SandOS.Phone.Codec`), or `:error`."
  def item(%{type: kind, attributes: a} = i) when kind in [:pin, :reminder] do
    {description, calendar} = event(i.parent, a)

    {:ok,
     %{
       id: i.id,
       kind: kind,
       parent: i.parent,
       start: i.timestamp,
       minutes: i.duration,
       # Flags of PebbleOS's timeline items: floating, all day.
       local?: flag?(i.flags, 2) or flag?(i.flags, 4),
       all_day?: flag?(i.flags, 4),
       title: Map.get(a, :title) || Map.get(a, :short_title) || "",
       subtitle: Map.get(a, :subtitle),
       location: Map.get(a, :location_name),
       body: shorten(Map.get(a, :body) || description),
       calendar: calendar
     }}
  end

  def item(_), do: :error

  # The description and the calendar's name of a calendar event. The phone app
  # sends paragraphs, each with a heading: the description first, without one, and
  # the name last. It cuts them all together at 1024 bytes, so that the name is
  # missing after very many attendees: then there are fewer than headings.
  defp event(@calendar_app, %{headings: headings, paragraphs: paragraphs}) do
    headings = :binary.split(headings, <<0>>, [:global])
    paragraphs = :binary.split(paragraphs, <<0>>, [:global])
    name = List.last(paragraphs)

    {if(hd(headings) == "", do: hd(paragraphs)),
     if(name != "" and length(paragraphs) == length(headings), do: name)}
  end

  defp event(_, _), do: {nil, nil}

  defp flag?(flags, bit), do: rem(div(flags, bit), 2) == 1

  # Not in the middle of a character.
  defp shorten(text) when is_binary(text) and byte_size(text) > @max_body do
    cut = whole(:binary.part(text, 0, @max_body))
    cut <> "…"
  end

  defp shorten(text), do: text

  defp whole(text) do
    if :unicode.characters_to_list(text) |> is_list(),
      do: text,
      else: whole(:binary.part(text, 0, byte_size(text) - 1))
  end

  @doc "When it starts, in seconds of local time."
  def local_start(%{local?: true, start: start}, _offset), do: start
  def local_start(%{start: start}, offset), do: start + offset

  @doc "When it is over, in seconds of local time."
  def local_end(%{all_day?: true} = item, offset),
    do: local_start(item, offset) + max(item.minutes * 60, 86_400)

  def local_end(item, offset), do: local_start(item, offset) + item.minutes * 60

  @doc "The reminders to show at `now`, and those left. One long past is in neither."
  def split_due(items, now, offset) do
    {due, rest} = Enum.split_with(items, fn i -> i.kind == :reminder and local_start(i, offset) <= now end)
    {for(i <- due, now - local_start(i, offset) <= @late_s, do: i), rest}
  end

  @doc "Without the pins that ended too long ago."
  def current(items, now, offset),
    do: Enum.reject(items, fn i -> i.kind == :pin and local_end(i, offset) < now - @past_s end)

  # Server

  @impl true
  def init(_) do
    :ok = SandOS.Time.subscribe(:minute)
    {:ok, %{items: SandOS.Storage.load(@file_name, []), due: [], write: nil}}
  end

  @impl true
  def handle_call({:insert, item}, _from, state) do
    items = [item | without(state.items, item.kind, item.id)]
    {now, offset} = now()
    items = current(items, now, offset)

    if length(items) > @max,
      do: {:reply, {:error, :full}, state},
      else: {:reply, :ok, changed(state, items)}
  end

  def handle_call({:delete, kind, id}, _from, state) do
    items = without(state.items, kind, id)
    items = if kind == :pin, do: Enum.reject(items, &(&1.kind == :reminder and &1.parent == id)), else: items
    {:reply, :ok, changed(state, items)}
  end

  def handle_call({:clear, kind}, _from, state),
    do: {:reply, :ok, changed(state, Enum.reject(state.items, &(&1.kind == kind)))}

  def handle_call(:pins, _from, state) do
    {now, offset} = now()

    pins =
      for(i <- state.items, i.kind == :pin, do: i)
      |> Enum.sort_by(fn i -> {local_start(i, offset), i.title} end)

    {:reply, {pins, now, offset}, state}
  end

  def handle_call(:due, _from, state), do: {:reply, List.first(state.due), state}

  def handle_call({:done, id}, _from, state),
    do: {:reply, :ok, changed(%{state | due: without(state.due, :reminder, id)}, state.items)}

  def handle_call(:write_now, _from, state) do
    if state.write, do: :erlang.cancel_timer(state.write)
    {:reply, :ok, if(state.write, do: write(state), else: state)}
  end

  @impl true
  def handle_cast({:snooze, reminder}, state) do
    {now, offset} = now()
    start = if reminder.local?, do: now + @snooze_s, else: now - offset + @snooze_s
    {:noreply, changed(state, [%{reminder | start: start} | state.items])}
  end

  @impl true
  def handle_info({:sandos_time, :minute, _}, state) do
    {now, offset} = now()

    case split_due(state.items, now, offset) do
      {_, items} when length(items) == length(state.items) ->
        {:noreply, state}

      {due, items} ->
        if due != [], do: show()
        # Earlier ones may not be answered yet.
        {waiting, _} = split_due(state.due, now, offset)
        {:noreply, changed(%{state | due: waiting ++ due}, items)}
    end
  end

  def handle_info(:write, state), do: {:noreply, write(state)}
  def handle_info(_, state), do: {:noreply, state}

  # With the reminders not answered yet: after a restart they are due again.
  defp write(state) do
    SandOS.Storage.save(@file_name, state.due ++ state.items)
    %{state | write: nil}
  end

  defp show do
    IO.puts("sandos: reminder")
    unless SandOS.QuietTime.on?() do
      SandOS.Power.vibrate(:double)
      SandOS.Power.light_on()
    end

    SandOS.Apps.open_async(SandOS.Timeline.Reminder)
  end

  defp changed(state, items) do
    write = state.write || :erlang.send_after(@write_after_ms, self(), :write)
    %{state | items: items, write: write}
  end

  defp without(items, kind, id), do: Enum.reject(items, &(&1.kind == kind and &1.id == id))

  # Local time in seconds since 1970, and its distance from UTC.
  defp now do
    {date, time} = SandOS.Time.now()
    {:calendar.datetime_to_gregorian_seconds({date, time}) - 62_167_219_200, SandOS.Time.utc_offset()}
  end
end
