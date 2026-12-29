defmodule SandOS.BluetoothTest do
  use ExUnit.Case, async: true

  alias SandOS.Bluetooth
  alias SandOS.Bluetooth.Pairing

  test "addresses read most significant byte first" do
    assert Bluetooth.format_address(<<0x01, 0xAF, 0, 0x90, 0, 0xC0>>) == "C0:00:90:00:AF:01"
  end

  test "new phones pair with no phone yet, or while a screen allows it" do
    assert Bluetooth.pairable?(false, [])
    refute Bluetooth.pairable?(true, [])
    assert Bluetooth.pairable?(true, [self()])
  end

  test "codes are shown as phones show them" do
    assert Pairing.spaced("012345") == "012 345"
    assert Pairing.spaced("") == ""
  end

  test "the pairing screen shows the phone and the code, whatever the name" do
    for {name, shown} <- [{"Phone", "Phone"}, {nil, "Unknown phone"}] do
      texts = for cmd <- Pairing.draw({:confirm, name, "012345"}, {200, 228}), elem(cmd, 0) == :text, do: elem(cmd, 4)
      assert shown in texts
      assert "012 345" in texts
    end
  end
end
