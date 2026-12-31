defmodule SandOS.Notify.Look do
  @moduledoc """
  The icon and the colour of a notification, by the app it is from. The apps
  and their colours are those PebbleOS knows (`ancs_known_apps.h`); the icons
  are our own.

  An iPhone tells the app's id. The Pebble app sends the number of an icon of
  PebbleOS, and a colour. What the user chose for an app there goes first
  (`SandOS.Notify.Prefs`).
  """

  import Bitwise

  alias SandOS.UI.Color

  # Colours as for `Color.rgb/3`.
  @apps %{
    "com.airmailapp.iphone" => {:airmail, {0, 1, 3}},
    "com.amazon.Amazon" => {:amazon, {3, 2, 0}},
    "com.apple.facetime" => {:facetime, {0, 2, 0}},
    "com.apple.mobilecal" => {:calendar, {3, 0, 0}},
    "com.apple.mobilemail" => {:mail, {0, 2, 3}},
    "com.apple.mobilephone" => {:call, {1, 2, 3}},
    "com.apple.mobileslideshow" => {:ios_photos, {0, 1, 3}},
    "com.apple.MobileSMS" => {:message, {0, 2, 0}},
    "com.apple.reminders" => {:reminder, {3, 0, 1}},
    "com.atebits.Tweetie2" => {:twitter, {0, 2, 3}},
    "com.automattic.beeper" => {:beeper, {2, 0, 3}},
    "com.blackberry.bbm1" => {:bbm, {1, 1, 1}},
    "com.bunq.ios" => {:pay, {0, 2, 3}},
    "com.burbn.barcelona" => {:threads, {1, 1, 1}},
    "com.burbn.instagram" => {:instagram, {0, 1, 2}},
    "com.duolingo.DuolingoMobile" => {:duolingo, {0, 3, 0}},
    "com.ebay.iphone" => {:ebay, {3, 0, 0}},
    "com.facebook.Facebook" => {:facebook, {0, 1, 2}},
    "com.facebook.Messenger" => {:messenger, {0, 1, 3}},
    "com.foursquare.robin" => {:swarm, {3, 1, 0}},
    "com.getpebble.pebbletime" => {:flag, {3, 1, 0}},
    "com.getpebble.pebbletime.enterprise" => {:flag, {3, 1, 0}},
    "com.google.calendar" => {:calendar, {1, 1, 3}},
    "com.google.Dynamite" => {:google_chat, {0, 3, 0}},
    "com.google.Gmail" => {:gmail, {3, 0, 0}},
    "com.google.GoogleMobile" => {:bell, {0, 1, 3}},
    "com.google.hangouts" => {:hangouts, {0, 2, 1}},
    "com.google.inbox" => {:inbox, {0, 1, 3}},
    "com.google.ios.youtube" => {:youtube, {3, 0, 0}},
    "com.google.Maps" => {:maps, {0, 1, 3}},
    "com.google.photos" => {:google_photos, {0, 1, 3}},
    "com.google.tasks" => {:google_tasks, {0, 1, 3}},
    "com.hammerandchisel.discord" => {:discord, {1, 0, 2}},
    "com.hipchat.ios" => {:hipchat, {0, 1, 2}},
    "com.iwilab.KakaoTalk" => {:kakaotalk, {3, 3, 0}},
    "com.kik.chat" => {:kik, {0, 2, 0}},
    "com.linkedin.LinkedIn" => {:linkedin, {0, 1, 2}},
    "com.microsoft.Office.Outlook" => {:outlook, {0, 1, 2}},
    "com.microsoft.skype.teams" => {:teams, {1, 0, 2}},
    "com.orchestra.v2" => {:mailbox, {0, 2, 3}},
    "com.reddit.Reddit" => {:reddit, {3, 1, 0}},
    "com.revolut.revolut" => {:pay, {1, 1, 1}},
    "com.skype.skype" => {:skype, {0, 2, 3}},
    "com.tapbots.Tweetbot3" => {:twitter, {0, 2, 3}},
    "com.tencent.xin" => {:wechat, {1, 2, 0}},
    "com.tinyspeck.chatlyio" => {:slack, {3, 0, 1}},
    "com.toyopagroup.picaboo" => {:snapchat, {3, 3, 1}},
    "com.tplink.tapo" => {:tapo, {0, 2, 3}},
    "com.transferwise.Transferwise" => {:pay, {0, 3, 0}},
    "com.ubnt.protect" => {:unifi, {0, 1, 3}},
    "com.valvesoftware.Steam" => {:steam, {0, 1, 2}},
    "com.viber" => {:viber, {2, 0, 3}},
    "com.yahoo.Aerogram" => {:yahoo_mail, {1, 0, 2}},
    "de.no26.Number26" => {:pay, {1, 2, 2}},
    "im.vector.app" => {:element, {1, 3, 2}},
    "io.element.elementx" => {:element, {0, 1, 0}},
    "io.robbie.HomeAssistant" => {:home_assistant, {0, 2, 3}},
    "jp.naver.line" => {:line, {0, 2, 0}},
    "net.whatsapp.WhatsApp" => {:whatsapp, {0, 2, 0}},
    "org.whispersystems.signal" => {:signal, {0, 1, 3}},
    "ph.telegra.Telegraph" => {:telegram, {0, 2, 3}},
    "tv.twitch" => {:twitch, {2, 0, 3}},
    "us.zoom.videomeetings" => {:zoom, {0, 2, 3}},
    "xyz.blueskyweb.app" => {:bluesky, {0, 2, 3}}
  }

  # PebbleOS's icons, by number (TIMELINE_RESOURCE_*, less the top bit).
  @icons %{
    0x01 => :bell,
    0x02 => :call,
    0x03 => :reminder,
    0x04 => :flag,
    0x05 => :whatsapp,
    0x06 => :twitter,
    0x07 => :telegram,
    0x08 => :hangouts,
    0x09 => :gmail,
    0x0A => :messenger,
    0x0B => :facebook,
    0x0D => :alarm,
    0x0E => :sun_cloud,
    0x10 => :sun,
    0x13 => :mail,
    0x15 => :calendar,
    0x19 => :cloud,
    0x20 => :rain,
    0x21 => :snow,
    0x23 => :music,
    0x25 => :sun_cloud,
    0x26 => :pay,
    0x28 => :calendar,
    0x2D => :message,
    0x31 => :call,
    0x34 => :rain,
    0x35 => :snow,
    0x3A => :bbm,
    0x3B => :instagram,
    0x3C => :mailbox,
    0x3D => :inbox,
    0x40 => :outlook,
    0x43 => :line,
    0x44 => :skype,
    0x45 => :snapchat,
    0x46 => :viber,
    0x47 => :wechat,
    0x48 => :yahoo_mail,
    0x4B => :call,
    0x4C => :message,
    0x4D => :hipchat,
    0x4E => :call,
    0x4F => :kakaotalk,
    0x50 => :kik,
    0x5F => :call,
    0x52 => :maps,
    0x53 => :settings,
    0x54 => :sun,
    0x55 => :sun,
    0x60 => :calendar,
    0x65 => :moon,
    0x6E => :facetime,
    0x6F => :amazon,
    0x70 => :maps,
    0x71 => :google_photos,
    0x72 => :ios_photos,
    0x73 => :linkedin,
    0x74 => :slack,
    0x78 => :beeper,
    0x79 => :discord,
    0x7A => :bluesky,
    0x7B => :duolingo,
    0x7C => :element,
    0x7D => :google_chat,
    0x7E => :google_tasks,
    0x7F => :home_assistant,
    0x80 => :steam,
    0x81 => :teams,
    0x82 => :threads,
    0x83 => :unifi,
    0x84 => :zoom,
    0x85 => :ebay,
    0x86 => :youtube,
    0x87 => :signal,
    0x88 => :twitch,
    0x89 => :airmail,
    0x8A => :reddit,
    0x8B => :swarm,
    0x8C => :tapo
  }

  @doc "The name of the icon, and the colour. A bell on orange for an app not known."
  def of(%{attributes: a} = item) do
    {icon, color} =
      case Map.get(@apps, Map.get(a, :app_id)) do
        {icon, {r, g, b}} -> {icon, Color.rgb(r, g, b)}
        nil -> {sent_icon(a) || by_category(Map.get(item, :category)), sent_color(a) || Color.rgb(3, 1, 0)}
      end

    {Map.get(@icons, Map.get(item, :icon)) || icon, Map.get(item, :color) || color}
  end

  @doc "Black or white, whichever can be read on a colour."
  def on(color) do
    light = 2 * (color >>> 4 &&& 3) + 5 * (color >>> 2 &&& 3) + (color &&& 3)
    if light > 14, do: Color.black(), else: Color.white()
  end

  defp sent_icon(%{tiny_icon: <<n::little-32>>}) when n >= 0x80000000, do: Map.get(@icons, n - 0x80000000)
  defp sent_icon(_), do: nil

  # A colour that is not opaque is none.
  defp sent_color(%{background_color: <<color>>}) when color >= 0xC0, do: color
  defp sent_color(_), do: nil

  # Of iOS, which knows it of apps we do not.
  defp by_category(c) when c in [:incoming_call, :missed_call, :voicemail], do: :call
  defp by_category(:email), do: :mail
  defp by_category(:schedule), do: :calendar
  defp by_category(_), do: :bell

  @doc "All apps known, for the tests."
  def apps, do: @apps

  @doc "All icons the Pebble app can ask for, for the tests."
  def icons, do: @icons
end
