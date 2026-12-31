defmodule TextCheck do
  @moduledoc """
  Checks in the emulator which characters the display has, and that those that
  cannot be seen take no room; then shows samples. Run by tools/text-check.sh.
  """
  alias SandOS.{Display, UI}

  @fonts [:gothic_14, :gothic_18, :gothic_18_bold, :gothic_24, :gothic_24_bold, :gothic_28, :gothic_28_bold]
  # Not in any of our fonts: a box is drawn.
  @box "日"

  def start do
    spawn(&check/0)
    SandOS.run(watchface: TextCheck.Face, apps: [])
  end

  defp check do
    Process.sleep(1500)

    results =
      for font <- @fonts, {name, test} <- tests() do
        ok = test.(fn text -> Display.text_width(text, font) end, font)
        if !ok, do: IO.puts("text_check: FAILED: #{name} in #{font}")
        ok
      end

    # A clock's font has the emoji only.
    ok = Display.text_width("😀", :leco_42_numbers) == Display.text_width("😀", :gothic_28) and Enum.all?(results, & &1)
    IO.puts("text_check: #{length(results)} checks")
    IO.puts("text_check: #{if ok, do: "PASS", else: "FAIL"}")
  end

  defp tests do
    [
      {"Cyrillic", fn w, _ -> w.("Привет") > w.("П") * 3 and w.("ШШШШ") != 4 * w.(@box) end},
      {"narrow letters differ from wide ones", fn w, _ -> w.("і") < w.("Ш") and w.("ι") < w.("Ω") end},
      {"joined emoji are one", fn w, _ -> w.("👩‍👩‍👧‍👦") == w.("👩") and w.("🤷🏽‍♂️") == w.("🤷") end},
      {"skin colour, variation selectors", fn w, _ -> w.("👍🏽") == w.("👍") and w.("❤️") == w.("❤") end},
      {"two emoji are two", fn w, _ -> w.("👍👍") == 2 * w.("👍") end},
      {"a flag is its letters", fn w, _ -> w.("🇨🇦") == w.("CA") end},
      {"accents of their own take no room", fn w, _ -> w.("e\u0301") == w.("e") end},
      {"marks of the direction take no room", fn w, _ -> w.("\u200Eab\u202C") == w.("ab") end},
      {"a character cut off is left out", fn w, _ -> w.("ab" <> <<0xF0, 0x9F, 0x98>>) == w.("ab") end},
      {"what is in no font is a box", fn w, _ -> w.(@box) > 0 and w.("日本") == 2 * w.(@box) end},
      {"cutting leaves emoji whole",
       fn w, font ->
         cut = UI.fit("👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦", font, w.("👩👩") + w.("…"))
         w.(cut) == w.("👩👩") + w.("…") and :binary.last(cut) == 0xA6
       end},
      {"cutting text that is cut off already",
       fn w, font -> w.(UI.fit("aaaaaaaa" <> <<0xF0, 0x9F>>, font, w.("aaaa"))) <= w.("aaaa") end},
      {"a long row of emoji is broken into lines",
       fn w, font ->
         lines = SandOS.Notify.View.wrap("hi 😂😂😂😂😂😂😂😂😂😂😂😂", font, w.("😂😂😂😂😂"))
         length(lines) == 4 and Enum.all?(lines, fn {line, _} -> w.(line) <= w.("😂😂😂😂😂") end)
       end}
    ]
  end
end

defmodule TextCheck.Face do
  @moduledoc "Samples, one page after the other."
  use SandOS.App, type: :watchface, name: "Text"
  alias SandOS.UI.Color

  @pages [
    [
      {"Hello Привет Γειά", :gothic_14},
      {"Hello Привет Γειά", :gothic_18},
      {"Hello Привет Γειά", :gothic_18_bold},
      {"Hello Привет Γειά", :gothic_24},
      {"Hello Привет Γειά", :gothic_24_bold},
      {"Hello Привет", :gothic_28},
      {"Hello Привет", :gothic_28_bold},
      {"Việt Nam Łódź →≤√★", :gothic_24}
    ],
    [
      {"Lunch? 😀🍕🎉👍🏽❤️🔥", :gothic_14},
      {"Lunch? 😀🍕🎉👍🏽❤️🔥", :gothic_18},
      {"Yes 😀🍕🎉👍🏽❤️🔥", :gothic_24},
      {"😀🍕🎉👍🏽❤️🔥", :gothic_28_bold},
      {"👩‍👩‍👧‍👦 🏳️‍🌈 🇨🇦 🤷🏽‍♂️ 1️⃣", :gothic_24_bold},
      {"10:09 😀", :leco_42_numbers}
    ]
  ]

  def init(_) do
    :erlang.send_after(4000, self(), :next)
    {:ok, 0}
  end

  def handle_info(:next, 0), do: {:ok, 1}
  def handle_info(_, page), do: {:ok, page}

  def render(page) do
    {commands, _} =
      Enum.reduce(Enum.at(@pages, page), {[{:fill, Color.white()}], 2}, fn {text, font}, {commands, y} ->
        {[{:text, 4, y, text, font, Color.black()} | commands], y + SandOS.Display.font_height(font) + 5}
      end)

    Enum.reverse(commands)
  end
end
