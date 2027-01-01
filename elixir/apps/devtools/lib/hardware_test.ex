defmodule Devtools.HardwareTest do
  @moduledoc """
  Tries the watch's hardware out, one page per part. Up and Down change
  something, Select does something, Back returns to the list.

  Results of the drivers are shown as they are (`ok`, or an errno): on a
  watch there is no console to read them from.
  """
  # The touch page follows the finger wherever it goes.
  use SandOS.App, name: "Hardware test", icon: :chip, swipe_back: false

  alias SandOS.UI
  alias SandOS.UI.{Color, Menu}

  @compile {:no_warn_undefined, [:sandos_power, :sandos_input, :sandos_accel]}

  @pages [
    colors: "Colors",
    motion: "Motion",
    buttons: "Buttons",
    touch: "Touch",
    light: "Backlight",
    vibe: "Vibration",
    shake: "Shake",
    battery: "Battery",
    sleep: "Sleep test",
    log: "Sleep log",
    crashes: "Crashes",
    notify: "Notify log",
    clock: "Set clock"
  ]

  @screens [:palette, :white, :black, :red, :green, :blue]
  @fields [:zone, :hour, :minute, :day, :month, :year]
  @max_dots 40
  @frame_ms 50
  @light_ms 250
  @battery_ms 1000
  # What the sleep test compares: {name, touch on?, shakes on?}
  @phases [
    {"All on", true, true},
    {"No touch", false, true},
    {"No shake", true, false},
    {"Neither", false, false}
  ]
  # The backlight goes off and the screen is out before a phase is measured.
  @settle_ms 5000

  def init(_), do: {:ok, menu(0)}

  defp menu(selected),
    do: %{page: nil, menu: %{title: "Hardware test", items: Keyword.values(@pages), selected: selected}}

  # Opening a page

  def handle_input({:button, dir, :pressed}, %{page: nil} = s) when dir in [:up, :down],
    do: {:ok, %{s | menu: Menu.move(s.menu, dir, nil)}}

  def handle_input({:button, :select, :pressed}, %{page: nil} = s) do
    {page, _} = Enum.at(@pages, s.menu.selected)
    {:ok, open(page) |> Map.put(:page, page) |> Map.put(:menu, s.menu)}
  end

  def handle_input({:scroll, dir}, %{page: nil} = s), do: {:ok, %{s | menu: Menu.scroll(s.menu, dir)}}

  def handle_input({:tap, _x, y}, %{page: nil} = s) do
    case Menu.tap(s.menu, y, SandOS.Display.size()) do
      nil -> {:ok, s}
      menu -> handle_input({:button, :select, :pressed}, %{s | menu: menu})
    end
  end

  def handle_input(_, %{page: nil} = s), do: {:ok, s}
  def handle_input(event, s), do: {:ok, input(s.page, event, s)}

  def handle_back(%{page: nil}), do: :close

  def handle_back(s) do
    leave(s)
    {:ok, menu(s.menu.selected)}
  end

  defp leave(%{page: :light}), do: SandOS.Power.light_on()
  defp leave(%{page: :vibe}), do: :sandos_power.vibe(0)
  defp leave(%{page: :clock}), do: SandOS.Time.unsubscribe(:second)
  defp leave(%{page: :sleep} = s), do: parts(s, true, true)
  defp leave(_), do: :ok

  defp open(:colors), do: %{screen: 0}

  defp open(:motion) do
    :erlang.send_after(@frame_ms, self(), :frame)
    %{frame: 0}
  end

  defp open(:buttons), do: %{counts: %{up: 0, select: 0, down: 0}, held: []}
  defp open(:touch), do: %{dots: [], last: nil, gesture: nil}

  defp open(:light) do
    send(self(), :light)
    %{level: 60, result: :ok, lux: nil}
  end

  defp open(:vibe), do: %{strength: 100, result: nil, count: 0}
  defp open(:shake), do: %{count: 0}

  defp open(:battery) do
    :erlang.send_after(@battery_ms, self(), :battery)
    %{battery: :sandos_power.battery(), percent: SandOS.Power.battery().percent}
  end

  defp open(:sleep), do: %{secs: 60, run: nil, results: [], from: nil, touch: true, shake: true}

  defp open(:log), do: %{rows: SandOS.SleepLog.rows(), row: 0, detail: false}

  defp open(:crashes), do: %{rows: SandOS.CrashLog.all(), row: 0, detail: false}

  defp open(:notify), do: %{rows: SandOS.Notify.Log.all()}

  defp open(:clock) do
    :ok = SandOS.Time.subscribe(:second)
    %{time: SandOS.Time.now(), field: 0}
  end

  # Input, per page

  defp input(:colors, {:button, dir, :pressed}, s) when dir in [:up, :down],
    do: %{s | screen: step(s.screen, dir, length(@screens))}

  defp input(:buttons, {:button, b, :pressed}, s) when b in [:up, :select, :down],
    do: %{s | counts: Map.put(s.counts, b, s.counts[b] + 1), held: [b | List.delete(s.held, b)]}

  defp input(:buttons, {:button, b, :released}, s), do: %{s | held: List.delete(s.held, b)}

  defp input(:touch, {:touch, phase, x, y}, s) do
    # A new touch starts a new trail.
    dots = if phase == :down, do: [], else: s.dots
    %{s | dots: Enum.slice([{x, y} | dots], 0, @max_dots), last: {phase, x, y}}
  end

  defp input(:touch, {:gesture, g}, s) when g != :shake, do: %{s | gesture: g}

  defp input(:light, {:button, dir, :pressed}, s) when dir in [:up, :down],
    do: measure(%{s | level: percent(s.level, dir)})

  defp input(:light, {:button, :select, :pressed}, s), do: measure(s)

  defp input(:vibe, {:button, dir, :pressed}, s) when dir in [:up, :down],
    do: %{s | strength: max(20, percent(s.strength, dir))}

  defp input(:vibe, {:button, :select, :pressed}, s) do
    result = :sandos_power.vibe(s.strength)
    :erlang.send_after(400, self(), :vibe_off)
    %{s | result: result, count: s.count + 1}
  end

  defp input(:shake, {:gesture, :shake}, s), do: %{s | count: s.count + 1}

  defp input(:sleep, {:button, dir, :pressed}, %{run: nil} = s) when dir in [:up, :down],
    do: %{s | secs: if(dir == :up, do: min(300, s.secs + 10), else: max(10, s.secs - 10))}

  defp input(:sleep, {:button, :select, :pressed}, %{run: nil} = s),
    do: phase(%{s | run: make_ref(), results: []})

  defp input(page, {:button, _, _}, %{rows: []} = s) when page in [:log, :crashes], do: s

  defp input(page, {:button, dir, :pressed}, s) when page in [:log, :crashes] and dir in [:up, :down],
    do: %{s | row: step(s.row, dir, length(s.rows))}

  defp input(page, {:button, :select, :pressed}, s) when page in [:log, :crashes],
    do: %{s | detail: not s.detail}

  defp input(:clock, {:button, :select, :pressed}, s),
    do: %{s | field: rem(s.field + 1, length(@fields))}

  defp input(:clock, {:button, dir, :pressed}, s) when dir in [:up, :down] do
    by = if dir == :up, do: 1, else: -1

    case Enum.at(@fields, s.field) do
      # Another local time for the same moment.
      :zone ->
        :ok = SandOS.Time.set_utc_offset(zone(SandOS.Time.utc_offset(), by))

      field ->
        time = adjust(SandOS.Time.now(), field, by)
        :ok = SandOS.Time.set_utc(epoch(time) - SandOS.Time.utc_offset())
    end

    %{s | time: SandOS.Time.now()}
  end

  defp input(_page, _event, s), do: s

  # Messages: late ones of a page that was left are ignored.

  def handle_info(:frame, %{page: :motion} = s) do
    :erlang.send_after(@frame_ms, self(), :frame)
    {:ok, %{s | frame: s.frame + 1}}
  end

  # SandOS.Power turns the light off a while after a button: put it back, but
  # not while it measures, which a shake starts too.
  def handle_info(:light, %{page: :light} = s) do
    :erlang.send_after(@light_ms, self(), :light)

    case SandOS.Power.lux() do
      :measuring -> {:ok, s}
      lux -> {:ok, light(%{s | lux: lux})}
    end
  end

  def handle_info(:vibe_off, s) do
    :sandos_power.vibe(0)
    {:ok, s}
  end

  def handle_info({:sandos_time, :second, time}, %{page: :clock} = s), do: {:ok, %{s | time: time}}

  def handle_info(:battery, %{page: :battery} = s) do
    :erlang.send_after(@battery_ms, self(), :battery)
    {:ok, %{s | battery: :sandos_power.battery(), percent: SandOS.Power.battery().percent}}
  end

  def handle_info({:sleep_start, run}, %{page: :sleep, run: run} = s) do
    :erlang.send_after(s.secs * 1000, self(), {:sleep_end, run})
    {:ok, %{s | from: :sandos_power.idle_times()}}
  end

  def handle_info({:sleep_end, run}, %{page: :sleep, run: run} = s) do
    split = SandOS.SleepLog.split(s.from, :sandos_power.idle_times())
    {:ok, phase(%{s | results: s.results ++ [split]})}
  end

  def handle_info(_, s), do: {:ok, s}

  # The sleep test's next phase, or its end.
  defp phase(s) do
    case Enum.at(@phases, length(s.results)) do
      nil ->
        %{parts(s, true, true) | run: nil}

      {_name, touch, shake} ->
        :erlang.send_after(@settle_ms, self(), {:sleep_start, s.run})
        parts(s, touch, shake)
    end
  end

  defp parts(s, touch, shake) do
    if touch != s.touch, do: :sandos_input.touch(touch)
    if shake != s.shake, do: :sandos_accel.shake(shake)
    %{s | touch: touch, shake: shake}
  end

  defp light(s), do: %{s | result: :sandos_power.backlight(s.level)}

  # Takes up to 0.4 s, with the backlight off.
  defp measure(s) do
    SandOS.Power.measure_light()
    s
  end

  # Pure helpers

  @doc false
  def step(i, :up, n), do: rem(i + n - 1, n)
  def step(i, :down, n), do: rem(i + 1, n)

  @doc false
  def percent(p, :up), do: min(100, p + 20)
  def percent(p, :down), do: max(0, p - 20)

  @doc "Moves a UTC offset in seconds by half hours, from -12 to +14 hours."
  def zone(offset, by), do: min(14 * 3600, max(-12 * 3600, offset + by * 1800))

  @doc false
  def zone_text(offset) do
    minutes = div(abs(offset), 60)
    sign = if offset < 0, do: "-", else: "+"
    "UTC" <> sign <> UI.two_digits(div(minutes, 60)) <> ":" <> UI.two_digits(rem(minutes, 60))
  end

  @doc "A current in microamps, positive while the battery supplies it."
  def current_text(ua) do
    a = abs(ua)
    ma = "#{div(a, 1000)}.#{div(rem(a, 1000), 100)} mA"
    if ua < 0, do: "charging at " <> ma, else: "using " <> ma
  end

  @doc "What the charger does. It reports nothing while it is off or unplugged."
  def charge_text(:unknown), do: "not charging"
  def charge_text(:full), do: "full"
  def charge_text(_), do: "charging"

  @doc "The part of the time since boot in deep sleep, given in thousandths."
  def asleep_text(:undefined), do: "never asleep"
  def asleep_text(n), do: "asleep #{div(n, 10)}.#{rem(n, 10)}% since boot"

  @doc "The deepest state's part of the time, and the time awake, in percent."
  def split_text(split) do
    awake = max(0, 1000 - Enum.sum(split))
    "#{thousandths(deep(split))}  #{thousandths(awake)}"
  end

  defp deep(split), do: Enum.at(split, length(split) - 1)

  defp log_time(%{time: {_, {h, m, _}}}), do: UI.two_digits(h) <> ":" <> UI.two_digits(m)

  defp crash_time(%{time: {{_, m, d}, {h, mi, _}}}),
    do: "#{d}/#{m} " <> UI.two_digits(h) <> ":" <> UI.two_digits(mi)

  @doc "Milliseconds as seconds with one decimal."
  def seconds(ms), do: "#{div(ms, 1000)}.#{div(rem(ms, 1000), 100)}"

  @doc "The Pebble Time 2's part behind a pin or an interrupt line."
  def cause_text({:pin, 26}), do: "charger chip"
  def cause_text({:pin, 27}), do: "touch"
  def cause_text({:pin, n}) when n in 34..37, do: "button"
  def cause_text({:pin, 38}), do: "motion"
  def cause_text({:pin, 44}), do: "heart rate"
  def cause_text({:irq, 46}), do: "timer"
  def cause_text({:irq, 49}), do: "clock chip"
  def cause_text({:irq, 58}), do: "Bluetooth core"
  def cause_text({:irq, 59}), do: "console"
  # The SoC's always-on block, with no interrupt pending: a source stuck on.
  def cause_text({:aon, 1}), do: "stuck: pins"
  def cause_text({:aon, 2}), do: "stuck: timer"
  def cause_text({:aon, 6}), do: "stuck: BT req"
  def cause_text({:aon, 7}), do: "stuck: BT irq"
  def cause_text({kind, n}), do: "#{kind} #{n}"

  defp thousandths(n), do: "#{div(n, 10)}.#{rem(n, 10)}"

  @doc "Moves one field of a local time, which wraps around within its range."
  def adjust({date, {h, mi, _s}}, :hour, by), do: {date, {rem(h + by + 24, 24), mi, 0}}
  def adjust({date, {h, mi, _s}}, :minute, by), do: {date, {h, rem(mi + by + 60, 60), 0}}

  def adjust({{y, m, d}, time}, :day, by) do
    n = :calendar.last_day_of_the_month(y, m)
    {{y, m, rem(d - 1 + by + n, n) + 1}, time}
  end

  def adjust({{y, m, d}, time}, :month, by), do: {clamp(y, rem(m - 1 + by + 12, 12) + 1, d), time}

  # The years the watch's clock holds, as far as 32 bit seconds go.
  def adjust({{y, m, d}, time}, :year, by), do: {clamp(min(2037, max(2000, y + by)), m, d), time}

  defp clamp(y, m, d), do: {y, m, min(d, :calendar.last_day_of_the_month(y, m))}

  @doc false
  def epoch(datetime), do: :calendar.datetime_to_gregorian_seconds(datetime) - 62_167_219_200

  # Drawing

  def render(%{page: nil} = s), do: Menu.render(s.menu, SandOS.Display.size())
  def render(s), do: page(s.page, s, SandOS.Display.size())

  defp page(:colors, %{screen: i}, {w, h}) do
    case Enum.at(@screens, i) do
      :palette -> [{:fill, Color.black()} | palette(w, h)]
      :white -> [{:fill, Color.white()}, {:frame, 0, 0, w, h, Color.red()}]
      :black -> [{:fill, Color.black()}, {:frame, 0, 0, w, h, Color.red()}]
      :red -> [{:fill, Color.red()}]
      :green -> [{:fill, Color.green()}]
      :blue -> [{:fill, Color.blue()}]
    end
  end

  # Tearing and wrong colors show here: a black screen, a white bar moving
  # across it, redrawn in full as fast as the stopwatch, twice over.
  defp page(:motion, %{frame: n}, {w, h}) do
    [
      {:fill, Color.black()},
      {:rect, rem(n * 5, w), 0, 20, h, Color.white()},
      {:text, 0, 90, w, "#{n}", :leco_42_numbers, Color.yellow(), :center}
    ]
  end

  defp page(:buttons, s, {w, _}) do
    rows =
      for {b, i} <- Enum.with_index([:up, :select, :down]) do
        y = 60 + i * 40
        held? = b in s.held

        [
          {:rect, 10, y, w - 20, 34, if(held?, do: Color.green(), else: Color.light_gray())},
          {:text, 20, y + 3, "#{b}", :gothic_24_bold, Color.black()},
          {:text, 0, y + 3, w - 20, "#{s.counts[b]}", :gothic_24_bold, Color.black(), :right}
        ]
      end

    title("Buttons", w) ++ Enum.flat_map(rows, fn row -> row end) ++ hint("BACK returns", w)
  end

  defp page(:touch, s, {w, _}) do
    last =
      case s.last do
        nil -> "touch the screen"
        {phase, x, y} -> "#{phase} #{x}, #{y}"
      end

    dots = for {x, y} <- s.dots, do: {:circle, x, y, 4, Color.red()}

    title("Touch", w) ++
      [{:text, 0, 40, w, last, :gothic_24_bold, Color.black(), :center}] ++
      if(s.gesture,
        do: [{:text, 0, 68, w, "#{s.gesture}", :gothic_18, Color.dark_gray(), :center}],
        else: []
      ) ++ dots
  end

  defp page(:light, s, {w, _}),
    do: value("Backlight", "#{s.level}%", light_text(s.lux, s.result), "UP / DOWN change it", w)

  defp page(:vibe, s, {w, _}) do
    note = if s.count == 0, do: "", else: "##{s.count}: #{result(s.result)}"
    value("Vibration", "#{s.strength}%", note, "SELECT buzzes · UP / DOWN", w)
  end

  defp page(:shake, s, {w, _}), do: value("Shake", "#{s.count}", "", "shake your wrist", w)

  defp page(:battery, %{battery: {mv, ua, mc, status, plugged}} = s, {w, _}) do
    plug = if plugged, do: "plugged in", else: "on battery"
    detail = "#{mv} mV · #{div(mc, 1000)} °C"

    value("Battery", "#{s.percent}%", detail, "#{plug}, #{charge_text(status)}", w) ++
      [
        {:text, 0, 145, w, current_text(ua), :gothic_24_bold, Color.black(), :center},
        {:text, 0, 174, w, asleep_text(:sandos_power.asleep()), :gothic_18, Color.black(), :center}
      ]
  end

  defp page(:battery, %{battery: error}, {w, _}), do: value("Battery", "?", result(error), "", w)

  defp page(:sleep, s, {w, _}) do
    rows =
      for {{name, _, _}, i} <- Enum.with_index(@phases) do
        y = 60 + i * 30

        text =
          cond do
            split = Enum.at(s.results, i) -> split_text(split)
            s.run != nil and i == length(s.results) -> "testing"
            true -> "-"
          end

        [
          {:text, 8, y, name, :gothic_24_bold, Color.black()},
          {:text, 0, y, w - 8, text, :gothic_24_bold, Color.black(), :right}
        ]
      end

    hint = if s.run, do: "leave the watch alone", else: "SELECT starts · #{s.secs} s each"

    title("Sleep test", w) ++
      [{:text, 0, 36, w - 8, "deep %  awake %", :gothic_18, Color.dark_gray(), :right}] ++
      Enum.flat_map(rows, fn row -> row end) ++ hint(hint, w)
  end

  # A row per hour, the current one first.
  defp page(:log, %{detail: false} = s, {w, _}) do
    first = max(0, s.row - 6)

    rows =
      for {row, i} <- Enum.with_index(Enum.slice(s.rows, first, 7)) do
        y = 50 + i * 21
        mark = if first + i == s.row, do: [{:rect, 0, y, w, 21, Color.light_gray()}], else: []

        mark ++
          [
            {:text, 4, y - 1, log_time(row), :gothic_18_bold, Color.black()},
            {:text, 0, y - 1, 92, "#{row.mv}", :gothic_18, Color.black(), :right},
            {:text, 0, y - 1, 142, thousandths(deep(row.split)), :gothic_18, Color.black(), :right},
            {:text, 0, y - 1, w - 4, "#{row.wakes}", :gothic_18, Color.black(), :right}
          ]
      end

    title("Sleep log", w) ++
      [
        {:text, 4, 32, "until", :gothic_14, Color.dark_gray()},
        {:text, 0, 32, 92, "mV", :gothic_14, Color.dark_gray(), :right},
        {:text, 0, 32, 142, "deep %", :gothic_14, Color.dark_gray(), :right},
        {:text, 0, 32, w - 4, "wakes", :gothic_14, Color.dark_gray(), :right}
      ] ++ Enum.flat_map(rows, fn row -> row end) ++ hint("SELECT: what woke it", w)
  end

  defp page(:log, s, {w, _}) do
    row = Enum.at(s.rows, s.row)

    rows =
      for {{cause, count, ms}, i} <- Enum.with_index(row.causes) do
        y = 56 + i * 23

        [
          {:text, 4, y, cause_text(cause), :gothic_18_bold, Color.black()},
          {:text, 0, y, 142, "#{count}", :gothic_18, Color.black(), :right},
          {:text, 0, y, w - 4, seconds(ms), :gothic_18, Color.black(), :right}
        ]
      end

    title("until #{log_time(row)}, #{row.minutes} min", w) ++
      [
        {:text, 4, 34, "deep %  awake %   #{split_text(row.split)}", :gothic_14, Color.dark_gray()},
        {:text, 0, 34, w - 4, "secs", :gothic_14, Color.dark_gray(), :right}
      ] ++ Enum.flat_map(rows, fn row -> row end) ++ hint("UP / DOWN: other hours", w)
  end

  defp page(:crashes, %{rows: []}, {w, _}), do: value("Crashes", "None", "", "", w)

  defp page(:crashes, %{detail: false} = s, {w, _}) do
    first = max(0, s.row - 3)

    rows =
      for {crash, i} <- Enum.with_index(Enum.slice(s.rows, first, 4)) do
        y = 34 + i * 41
        mark = if first + i == s.row, do: [{:rect, 0, y, w, 41, Color.light_gray()}], else: []

        mark ++
          [
            {:text, 4, y, crash.what, :gothic_18_bold, Color.black()},
            {:text, 4, y + 20, crash.reason, :gothic_14, Color.black()},
            {:text, 0, y + 20, w - 4, crash_time(crash), :gothic_14, Color.dark_gray(), :right}
          ]
      end

    title("Crashes", w) ++ Enum.flat_map(rows, fn row -> row end) ++ hint("SELECT: where", w)
  end

  defp page(:crashes, s, {w, _}) do
    crash = Enum.at(s.rows, s.row)
    times = if crash.count > 1, do: ", #{crash.count} times", else: ""

    where =
      for {{module, function}, i} <- Enum.with_index(crash.where) do
        y = 86 + i * 28

        # The firmware's have an address only, for tools/crash-where.sh.
        if module == "",
          do: [{:text, 4, y, function, :gothic_24_bold, Color.black()}],
          else: [
            {:text, 4, y, module, :gothic_14, Color.dark_gray()},
            {:text, 4, y + 12, function, :gothic_14_bold, Color.black()}
          ]
      end

    title(crash_time(crash), w) ++
      [
        {:text, 4, 30, crash.what, :gothic_18_bold, Color.black()},
        {:text, 4, 50, crash.reason, :gothic_18, Color.black()},
        {:text, 4, 71, "build #{crash.build}#{times}", :gothic_14, Color.dark_gray()}
      ] ++ Enum.flat_map(where, fn lines -> lines end) ++ hint("UP / DOWN: other crashes", w)
  end

  defp page(:notify, %{rows: []}, {w, _}), do: value("Notify log", "Empty", "", "", w)

  defp page(:notify, %{rows: rows}, {w, _}) do
    lines =
      for {{{h, m, s}, text}, i} <- Enum.with_index(rows) do
        time = UI.two_digits(h) <> ":" <> UI.two_digits(m) <> ":" <> UI.two_digits(s)
        y = 32 + i * 17
        [{:text, 2, y, time, :gothic_14, Color.dark_gray()}, {:text, 50, y, text, :gothic_14_bold, Color.black()}]
      end

    title("Notify log", w) ++ Enum.flat_map(lines, fn line -> line end)
  end

  defp page(:clock, %{time: {{y, m, d}, {h, mi, s}}} = state, {w, _}) do
    field = Enum.at(@fields, state.field)

    value(
      "Set clock",
      UI.two_digits(h) <> ":" <> UI.two_digits(mi) <> ":" <> UI.two_digits(s),
      "#{d} #{SandOS.Time.month_name(m)} #{y}",
      "SELECT: next · UP / DOWN: #{field}",
      w
    ) ++ [{:text, 0, 145, w, zone_text(SandOS.Time.utc_offset()), :gothic_18, Color.black(), :center}]
  end

  defp value(title, value, note, hint, w) do
    title(title, w) ++
      [
        {:text, 0, 70, w, value, :gothic_28_bold, Color.black(), :center},
        {:text, 0, 115, w, note, :gothic_18, Color.black(), :center}
      ] ++ hint(hint, w)
  end

  defp title(text, w) do
    [
      {:fill, Color.white()},
      {:rect, 0, 0, w, 30, Color.vivid_cerulean()},
      {:text, 0, 1, w, text, :gothic_24_bold, Color.white(), :center}
    ]
  end

  defp hint(text, w), do: [{:text, 0, 200, w, text, :gothic_14, Color.dark_gray(), :center}]

  # All 64 colors, 8 by 8.
  defp palette(w, h) do
    cw = div(w, 8)
    ch = div(h, 8)
    for i <- 0..63, do: {:rect, rem(i, 8) * cw, div(i, 8) * ch, cw, ch, 0xC0 + i}
  end

  defp result(:ok), do: "ok"
  defp result({:error, errno}), do: "error #{errno}"

  # The sensor is read at each button.
  defp light_text(lux, :ok) when lux != nil, do: "light around: #{lux} lux"
  defp light_text(_, result), do: result(result)
end
