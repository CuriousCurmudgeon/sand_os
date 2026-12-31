defmodule SandOS.Phone.Codec do
  @moduledoc """
  Pebble protocol payloads, decoded into terms and encoded back. Pure:
  tested on the host against libpebble2's own serialization.

  Endpoints and layouts follow libpebble2 (`libpebble2/protocol/system.py`)
  and PebbleOS's `pebble/kernel/system_versions.c`. Big-endian unless noted.
  """

  import Bitwise

  @clock 0x000B
  @system_version 0x0010
  @system_message 0x0012
  @ping 0x07D1
  @reset 0x07D3
  @factory_registry 0x1389
  @screenshot 0x1F40
  @blob_db 0xB1DB
  # The other way: the watch writes, the phone answers.
  @blob_db_2 0xB2DB
  @put_bytes 0xBEEF

  def endpoints,
    do: %{
      clock: @clock,
      system_version: @system_version,
      system_message: @system_message,
      ping: @ping,
      reset: @reset,
      blob_db: @blob_db,
      put_bytes: @put_bytes
    }

  # ---- Decoding: {endpoint, payload} -> term ---------------------------------

  def decode(@ping, <<0, cookie::32, _idle::binary>>), do: {:ping, cookie}
  def decode(@ping, <<1, cookie::32>>), do: {:pong, cookie}

  def decode(@clock, <<0>>), do: :get_time
  def decode(@clock, <<2, local::32>>), do: {:set_localtime, local}

  def decode(@clock, <<3, utc::32, offset::signed-16, len, name::binary-size(len), _::binary>>),
    do: {:set_utc, utc, offset * 60, name}

  def decode(@system_version, <<0>>), do: :version_request

  # A firmware from the phone, see SandOS.Phone.Update. The sizes are
  # little-endian: what an earlier try brought, and what comes now.
  def decode(@system_message, <<_, 0x01, done::little-32, left::little-32, _::binary>>),
    do: {:update_start, done, left}

  def decode(@system_message, <<_, 0x01, _::binary>>), do: {:update_start, 0, 0}
  def decode(@system_message, <<_, 0x02, _::binary>>), do: :update_complete
  def decode(@system_message, <<_, 0x03, _::binary>>), do: :update_failed
  def decode(@system_message, <<_, 0x0B, _::binary>>), do: :update_status_request
  def decode(@system_message, <<_, type, _::binary>>), do: {:system_message, type}

  # The factory registry: only the colour of the case is ever asked for.
  def decode(@factory_registry, <<0, 9, "mfg_color", _::binary>>), do: :color_request
  def decode(@factory_registry, <<0, _::binary>>), do: :registry_request

  def decode(@screenshot, <<0, _::binary>>), do: :screenshot_request

  def decode(@reset, <<cmd, _::binary>>), do: {:reset, reset_kind(cmd)}

  # BlobDB: little-endian. Databases: 1 pins, 2 apps, 3 reminders,
  # 4 notifications, 5 weather, 6 an iPhone's apps, 11 app glances.
  def decode(@blob_db, <<1, token::little-16, db, ks, key::binary-size(ks), vs::little-16, value::binary-size(vs)>>),
    do: {:blob_insert, token, db, key, value}

  def decode(@blob_db, <<4, token::little-16, db, ks, key::binary-size(ks)>>),
    do: {:blob_delete, token, db, key}

  def decode(@blob_db, <<5, token::little-16, db>>), do: {:blob_clear, token, db}
  def decode(@blob_db, <<_cmd, token::little-16, db, _::binary>>), do: {:blob_unknown, token, db}

  # What the phone answers to what the watch wrote.
  def decode(@blob_db_2, <<0x88, token::little-16, status>>), do: {:blob_written, token, status}

  # Put Bytes. Object types: 1 firmware, 2 recovery firmware, 3 system
  # resources, 5 app executable, 6 file, ...; bit 7 set means the init carries
  # an app install id instead of a bank and a filename.
  def decode(@put_bytes, <<1, size::32, type, app_id::32>>) when type >= 0x80,
    do: {:put_init, size, type - 0x80, {:app_id, app_id}}

  # Going on where an earlier try stopped.
  def decode(@put_bytes, <<1, size::32, type, _bank, 0xBE4354EF::32, offset::32>>) when type in 1..3,
    do: {:put_init, size, type, {:offset, offset}}

  def decode(@put_bytes, <<1, size::32, type, _::binary>>) when type in 1..3,
    do: {:put_init, size, type, {:offset, 0}}

  def decode(@put_bytes, <<1, size::32, type, _bank, name::binary>>),
    do: {:put_init, size, type, {:filename, cstring(name)}}

  def decode(@put_bytes, <<2, cookie::32, len::32, data::binary-size(len)>>), do: {:put_data, cookie, data}
  def decode(@put_bytes, <<3, cookie::32, crc::32>>), do: {:put_commit, cookie, crc}
  def decode(@put_bytes, <<4, cookie::32>>), do: {:put_abort, cookie}
  def decode(@put_bytes, <<5, cookie::32>>), do: {:put_install, cookie}

  def decode(endpoint, payload), do: {:unknown, endpoint, payload}

  defp cstring(bin) do
    case :binary.split(bin, <<0>>) do
      [s | _] -> s
    end
  end

  defp reset_kind(0x00), do: :reset
  defp reset_kind(0x01), do: :dump_core
  defp reset_kind(0xFE), do: :factory_reset
  defp reset_kind(0xFF), do: :prf
  defp reset_kind(other), do: other

  # ---- Encoding: term -> {endpoint, payload} --------------------------------

  def encode({:pong, cookie}), do: {@ping, <<1, cookie::32>>}
  def encode({:time, local}), do: {@clock, <<1, local::32>>}
  def encode({:update_started, answer}) do
    code = Map.fetch!(%{started: 1, cancelled: 2}, answer)
    {@system_message, <<0, 0x0A, code>>}
  end

  # What an interrupted update left: we start over, so nothing.
  def encode(:update_status), do: {@system_message, <<0, 0x0C, 0::16, 0::128>>}

  def encode({:color, color}), do: {@factory_registry, <<1, 4, color::32>>}
  def encode(:registry_error), do: {@factory_registry, <<0xFF>>}
  def encode({:version_response, info}), do: {@system_version, version_response(info)}

  # Version 2 is a byte per pixel. The pixels follow, over as many messages as
  # it takes.
  def encode({:screenshot, {width, height}, pixels}),
    do: {@screenshot, <<0, 2::32, width::32, height::32, pixels::binary>>}

  def encode({:screenshot_more, pixels}), do: {@screenshot, pixels}

  def encode({:screenshot_error, reason}) do
    code = Map.fetch!(%{malformed: 1, no_memory: 2, busy: 3}, reason)
    {@screenshot, <<code, 1::32, 0::32, 0::32>>}
  end

  @blob_statuses %{
    success: 0x01,
    general_failure: 0x02,
    invalid_operation: 0x03,
    invalid_database_id: 0x04,
    invalid_data: 0x05,
    key_does_not_exist: 0x06,
    database_full: 0x07,
    data_stale: 0x08,
    not_supported: 0x09,
    locked: 0x0A,
    try_later: 0x0B
  }

  def encode({:put_response, :ack, cookie}), do: {@put_bytes, <<1, cookie::32>>}
  def encode({:put_response, :nack, cookie}), do: {@put_bytes, <<2, cookie::32>>}

  def encode({:blob_response, token, status}),
    do: {@blob_db, <<token::little-16, Map.fetch!(@blob_statuses, status)>>}

  # Written as of 1970, so that it never takes the place of what the user chose
  # for the app on the phone. Muted on no day.
  def encode({:app_seen, token, app_id, name}) do
    value = <<0::32, 2, 0, 30, byte_size(name)::little-16, name::binary, 40, 1::little-16, 0>>

    {@blob_db_2,
     <<8, token::little-16, 6, 0::32, byte_size(app_id), app_id::binary, byte_size(value)::little-16,
       value::binary>>}
  end

  # ---- Timeline items (BlobDB values of pins, reminders, notifications) ----

  @item_types %{1 => :notification, 2 => :pin, 3 => :reminder}

  # Attribute ids of PebbleOS's timeline (attribute.h); the others are kept
  # by number.
  @attributes %{
    1 => :title,
    2 => :subtitle,
    3 => :body,
    4 => :tiny_icon,
    5 => :small_icon,
    6 => :large_icon,
    7 => :ancs_action,
    8 => :canned_response,
    9 => :short_title,
    11 => :location_name,
    12 => :sender,
    25 => :headings,
    26 => :paragraphs,
    28 => :background_color,
    30 => :app_name,
    40 => :mute_days,
    48 => :icon,
    49 => :vibration,
    50 => :mute_until,
    51 => :filters
  }

  @action_types %{
    1 => :ancs_dismiss,
    2 => :generic,
    3 => :response,
    4 => :dismiss,
    5 => :http,
    6 => :snooze,
    7 => :open_watchapp,
    8 => :empty,
    9 => :remove,
    10 => :open_pin
  }

  @doc """
  The attributes of BlobDB's settings of an iPhone's app, or `:error`. Actions
  may follow, for replies.
  """
  def decode_app_prefs(<<_flags::32, n_attrs, _n_actions, data::binary>>) do
    with {:ok, attrs, _} <- attributes(data, n_attrs, []), do: {:ok, attrs}
  end

  def decode_app_prefs(_), do: :error

  @doc "Decodes a timeline item, or returns `:error`."
  def decode_timeline_item(
        <<id::binary-16, parent::binary-16, timestamp::little-32, duration::little-16, type,
          flags::little-16, layout, data_len::little-16, n_attrs, n_actions,
          data::binary-size(data_len), _::binary>>
      ) do
    with {:ok, attrs, rest} <- attributes(data, n_attrs, []),
         {:ok, actions, _} <- actions(rest, n_actions, []) do
      {:ok,
       %{
         id: id,
         parent: parent,
         timestamp: timestamp,
         duration: duration,
         type: Map.get(@item_types, type, type),
         flags: flags,
         layout: layout,
         attributes: attrs,
         actions: actions
       }}
    end
  end

  def decode_timeline_item(_), do: :error

  defp attributes(rest, 0, acc), do: {:ok, Map.new(acc), rest}

  defp attributes(<<id, len::little-16, value::binary-size(len), rest::binary>>, n, acc),
    do: attributes(rest, n - 1, [{Map.get(@attributes, id, id), value} | acc])

  defp attributes(_, _, _), do: :error

  defp actions(rest, 0, acc), do: {:ok, Enum.reverse(acc), rest}

  defp actions(<<id, type, n_attrs, rest::binary>>, n, acc) do
    case attributes(rest, n_attrs, []) do
      {:ok, attrs, rest} ->
        actions(rest, n - 1, [%{id: id, type: Map.get(@action_types, type, type), attributes: attrs} | acc])

      :error ->
        :error
    end
  end

  defp actions(_, _, _), do: :error

  # ---- The watch's versions -------------------------------------------------

  @doc """
  The answer to the phone's version request. `info` has:

    * `:version` - firmware version tag, e.g. "v0.1.0-sandos"
    * `:commit` - up to 7 characters
    * `:timestamp` - build time, seconds since the epoch
    * `:slot` - the bootloader's slot the firmware runs from, 0 or 1, or `:undefined`
    * `:recovery` - the recovery firmware's `{version, commit, timestamp}`, or `:undefined`
    * `:hw_platform` - PebbleOS FirmwareMetadataPlatform number
    * `:board` - hardware version string
    * `:serial` - serial number, 12 characters
    * `:bt_address` - 6 bytes
    * `:language` - locale, e.g. "en_US"
    * `:capabilities` - list of capability atoms, see `capability_bits/1`
  """
  def version_response(info) do
    running =
      firmware(info.timestamp, info.version, info.commit, slot_flags(info.slot), info.hw_platform)

    # The phone app takes a watch without a recovery version for a broken one.
    recovery =
      case info.recovery do
        {tag, commit, timestamp} -> firmware(timestamp, tag, commit, 1, info.hw_platform)
        :undefined -> firmware(0, "", "", 1, info.hw_platform)
      end

    <<1>> <>
      running <>
      recovery <>
      <<0::32>> <>
      fixed(info.board, 9) <>
      fixed(info.serial, 12) <>
      info.bt_address <>
      <<0::32, 0::32>> <>
      fixed(info.language, 6) <>
      <<0::16>> <>
      <<capability_bits(info.capabilities)::little-64>> <>
      # is_unfaithful, activity insights version, javascript bytecode version
      <<0, 0::16, 0::16>>
  end

  # FirmwareMetadata's is_dual_slot and is_slot_0. The phone app picks a
  # bundle's build by them: without, it cannot read stock's (one per slot), and
  # thinks any of them may go straight over ours, without asking.
  defp slot_flags(0), do: 0b1100
  defp slot_flags(1), do: 0b0100
  defp slot_flags(:undefined), do: 0

  defp firmware(timestamp, tag, commit, flags, hw_platform) do
    <<timestamp::32>> <> fixed(tag, 32) <> fixed(commit, 8) <> <<flags, hw_platform, 1>>
  end

  # NUL-padded to n bytes, keeping a terminator when it fits.
  defp fixed(s, n) when byte_size(s) >= n, do: binary_part(s, 0, n)
  defp fixed(s, n), do: s <> :binary.copy(<<0>>, n - byte_size(s))

  # Bit positions of struct pbl_pp_capabilities (include/pbl/pp/protocol.h).
  @capabilities %{
    run_state: 0,
    infinite_log_dumping: 1,
    extended_music_service: 2,
    extended_notification_service: 3,
    lang_pack: 4,
    app_message_8k: 5,
    activity_insights: 6,
    voice_api: 7,
    send_text: 8,
    notification_filtering: 9,
    unread_coredump: 10,
    weather_app: 11,
    reminders_app: 12,
    workout_app: 13,
    smooth_fw_install_progress: 14,
    custom_vibe_pattern: 15,
    javascript_bytecode_version_appended: 16,
    imaging: 17,
    notification_image: 18,
    continue_fw_install_across_disconnect: 21,
    blob_db_version: 22,
    settings_sync: 23,
    weather_db_v4: 24,
    unknown_attributes: 25,
    notification_window_state: 26,
    app_permissions: 27,
    multiple_language_packs: 28,
    weather_db_sized_records: 29,
    platform_info_appended: 30
  }

  def capability_bits(caps) do
    Enum.reduce(caps, 0, fn cap, acc -> acc ||| 1 <<< Map.fetch!(@capabilities, cap) end)
  end
end
