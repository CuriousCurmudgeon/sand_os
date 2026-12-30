defmodule SandOS.TimelineTest do
  use ExUnit.Case

  alias SandOS.Phone.Codec
  alias SandOS.Timeline
  alias SandOS.Timeline.{App, View}

  @day 86_400
  # Tuesday 29 December 2026, 0:00
  @tuesday 1_798_502_400
  @noon @tuesday + 12 * 3600

  defp pin(start, minutes, more \\ []) do
    Map.merge(
      %{id: start, kind: :pin, parent: 0, start: start, minutes: minutes, local?: false, all_day?: false,
        title: "Pin", subtitle: nil, location: nil, body: nil},
      Map.new(more)
    )
  end

  # How the time reads is a setting.
  setup do
    start_supervised!(%{id: SandOS.Settings, start: {SandOS.Settings, :start_link, [[]]}})
    :ok
  end

  test "a calendar event as the phone sends it" do
    attr = fn id, text -> <<id, byte_size(text)::little-16, text::binary>> end
    attrs = attr.(1, "Lunch") <> attr.(11, "Cafe") <> attr.(3, String.duplicate("é", 400))

    bin =
      <<1::128, 2::128, @noon::little-32, 90::little-16, 2, 1::little-16, 2, byte_size(attrs)::little-16, 3, 0,
        attrs::binary>>

    assert {:ok, decoded} = Codec.decode_timeline_item(bin)
    assert {:ok, item} = Timeline.item(decoded)
    assert %{kind: :pin, title: "Lunch", location: "Cafe", minutes: 90, local?: false, all_day?: false} = item
    assert item.id == <<1::128>>
    assert String.valid?(item.body) and byte_size(item.body) < 310
    assert Timeline.item(%{decoded | type: :notification}) == :error
    assert {:ok, %{all_day?: true, local?: true}} = Timeline.item(%{decoded | flags: 5})
  end

  test "a calendar event names its calendar" do
    <<calendar_app::128>> = SandOS.Phone.AppMessage.uuid("6c6c6fc2-1912-4d25-8396-3547d1dfac5b")
    event = %{id: <<1::128>>, parent: <<calendar_app::128>>, timestamp: @noon, duration: 30, type: :pin, flags: 0}

    item = fn event, headings, paragraphs ->
      {:ok, item} = Timeline.item(Map.put(event, :attributes, %{title: "Plan", headings: headings, paragraphs: paragraphs}))
      item
    end

    work = item.(event, "\0Attendees\0Calendar", "Bring notes\0Al, Bo\0Work")
    assert %{calendar: "Work", body: "Bring notes"} = work
    assert View.heading(work, @noon, 0) == "Today 12:00 · Work"
    assert %{calendar: "Home", body: nil} = item.(event, "Calendar", "Home")
    # Cut before the name
    assert item.(event, "\0Attendees\0Calendar", "Bring notes\0Al, B…") |> Map.take([:calendar, :body]) == %{calendar: nil, body: "Bring notes"}
    # Not of the calendar
    assert item.(%{event | parent: <<2::128>>}, "Sun", "Rise").calendar == nil
    # Kept by an earlier version
    assert View.heading(pin(@noon, 30), @noon, 0) == "Today 12:00"
  end

  test "times are local, all-day events are local already" do
    offset = -5 * 3600
    assert View.range(pin(@noon, 90), offset) == "07:00 - 08:30"
    assert View.range(pin(@noon, 0), offset) == "07:00"
    all_day = pin(@tuesday, 1440, all_day?: true, local?: true)
    assert View.day(all_day, @tuesday + 3600, offset) == "Today"
    assert View.range(all_day, offset) == "all day"
    assert Timeline.local_end(all_day, offset) == @tuesday + @day
  end

  test "days are named" do
    names = for d <- -2..3, do: View.day(pin(@noon + d * @day, 0), @noon, 0)
    assert names == ["Sun 27", "Yesterday", "Today", "Tomorrow", "Thu 31", "Fri 1"]
  end

  test "opens at the first pin that is not over" do
    pins = [pin(@noon - 7200, 60), pin(@noon - 1800, 60), pin(@noon + 3600, 60)]
    assert App.next(pins, @noon, 0) == 1
    assert App.next(pins, @noon + @day, 0) == 2
    assert App.next([], @noon, 0) == 0
  end

  test "reminders come due once; one long past is dropped" do
    reminder = fn start -> pin(start, 0, kind: :reminder) end
    [soon, now, late] = [reminder.(@noon + 60), reminder.(@noon), reminder.(@noon - 2 * 3600)]
    pin = pin(@noon - 60, 30)
    assert Timeline.split_due([soon, now, late, pin], @noon, 0) == {[now], [soon, pin]}
  end

  test "pins go two days after their end" do
    old = pin(@noon - 2 * @day - 7200, 60)
    recent = pin(@noon - 2 * @day - 1800, 60)
    assert Timeline.current([old, recent], @noon, 0) == [recent]
  end
end
