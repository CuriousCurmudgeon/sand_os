defmodule Pos.Phone.Codec do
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

  def endpoints,
    do: %{clock: @clock, system_version: @system_version, system_message: @system_message, ping: @ping, reset: @reset}

  # ---- Decoding: {endpoint, payload} -> term ---------------------------------

  def decode(@ping, <<0, cookie::32, _idle::binary>>), do: {:ping, cookie}
  def decode(@ping, <<1, cookie::32>>), do: {:pong, cookie}

  def decode(@clock, <<0>>), do: :get_time
  def decode(@clock, <<2, local::32>>), do: {:set_localtime, local}

  def decode(@clock, <<3, utc::32, offset::signed-16, len, name::binary-size(len), _::binary>>),
    do: {:set_utc, utc, offset * 60, name}

  def decode(@system_version, <<0>>), do: :version_request

  def decode(@system_message, <<type, _::binary>>), do: {:system_message, type}

  def decode(@reset, <<cmd, _::binary>>), do: {:reset, reset_kind(cmd)}

  def decode(endpoint, payload), do: {:unknown, endpoint, payload}

  defp reset_kind(0x00), do: :reset
  defp reset_kind(0x01), do: :dump_core
  defp reset_kind(0x02), do: :factory_reset
  defp reset_kind(0xFF), do: :prf
  defp reset_kind(other), do: other

  # ---- Encoding: term -> {endpoint, payload} --------------------------------

  def encode({:pong, cookie}), do: {@ping, <<1, cookie::32>>}
  def encode({:time, local}), do: {@clock, <<1, local::32>>}
  def encode({:version_response, info}), do: {@system_version, version_response(info)}

  # ---- The watch's versions -------------------------------------------------

  @doc """
  The answer to the phone's version request. `info` has:

    * `:version` - firmware version tag, e.g. "v0.1.0-pos"
    * `:commit` - up to 7 characters
    * `:timestamp` - build time, seconds since the epoch
    * `:hw_platform` - PebbleOS FirmwareMetadataPlatform number
    * `:board` - hardware version string
    * `:serial` - serial number, 12 characters
    * `:bt_address` - 6 bytes
    * `:language` - locale, e.g. "en_US"
    * `:capabilities` - list of capability atoms, see `capability_bits/1`
  """
  def version_response(info) do
    running =
      firmware(info.timestamp, info.version, info.commit, 0, info.hw_platform)

    recovery = firmware(0, "", "", 1, info.hw_platform)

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
