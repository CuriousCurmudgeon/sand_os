defmodule ResetKeysCheck do
  @moduledoc """
  Checks the reset keys (firmware/src/reset_keys.c) in the emulator, across
  three boots, holding buttons with `:sandos_debug.button/2` (QEMU cannot hold
  one from outside). Run by tools/reset-keys-check.sh.

  The boot bits tell the boots apart, as the emulator keeps them across
  resets and has no bootloader to consume them:

    1. Fresh (no INITIALIZED bit): Back+Select held 3 s must not reboot;
       then held 6 s must reboot.
    2. INITIALIZED, no FORCE_PRF: Back+Select+Up held 6 s must reboot
       into recovery.
    3. FORCE_PRF set: PASS.
  """
  import Bitwise

  @compile {:no_warn_undefined, [:sandos_sys, :sandos_debug]}

  @initialized 1 <<< 0
  @force_prf 1 <<< 17

  def start do
    {at_boot, _now} = :sandos_sys.boot_bits()
    IO.puts("reset_keys_check: boot bits at boot 0x#{Integer.to_string(at_boot, 16)}")

    cond do
      (at_boot &&& @force_prf) != 0 ->
        IO.puts("reset_keys_check: Back+Select+Up rebooted into recovery: ok")
        IO.puts("reset_keys_check: PASS")

      (at_boot &&& @initialized) != 0 ->
        IO.puts("reset_keys_check: Back+Select rebooted: ok")
        hold([:back, :select, :up], 6000)
        fail("Back+Select+Up held 6 s did not reboot")

      true ->
        hold([:back, :select], 3000)
        IO.puts("reset_keys_check: Back+Select held 3 s did not reboot: ok")
        hold([:back, :select], 6000)
        fail("Back+Select held 6 s did not reboot")
    end

    :ok
  end

  defp hold(buttons, ms) do
    IO.puts("reset_keys_check: holding #{inspect(buttons)} for #{ms} ms")
    Enum.each(buttons, &(:ok = :sandos_debug.button(&1, true)))
    Process.sleep(ms)
    Enum.each(buttons, &(:ok = :sandos_debug.button(&1, false)))
    Process.sleep(500)
  end

  defp fail(why), do: IO.puts("reset_keys_check: FAIL: #{why}")
end
