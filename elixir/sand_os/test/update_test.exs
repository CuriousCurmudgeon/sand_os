defmodule SandOS.Phone.UpdateTest do
  use ExUnit.Case, async: true

  alias SandOS.Phone.{Codec, Update, UpdateScreen}

  # Notes what is asked of the flash; what it answers can be set.
  defmodule Flash do
    def start(kind, size), do: called({:start, kind, size})
    def write(data), do: called({:write, data})
    def commit(crc), do: called({:commit, crc})
    def finish, do: called(:finish)
    def abort, do: called(:abort)

    defp called(what) do
      send(self(), {:flash, what})
      Process.get(what, :ok)
    end
  end

  defp run(messages, update) do
    Enum.map_reduce(messages, update, fn message, update -> Update.step(message, update) end)
  end

  # An object, up to its commit. Gives its cookie.
  defp object(update, type, data) do
    {nil, update} = Update.step({:put_init, byte_size(data), type, {:offset, 0}}, update)
    {{:put_response, :ack, cookie}, update} = Update.step({:sandos_fw, :erased}, update)
    {{:put_response, :ack, ^cookie}, update} = Update.step({:put_data, cookie, data}, update)
    {{:put_response, :ack, ^cookie}, update} = Update.step({:put_commit, cookie, 7}, update)
    {cookie, update}
  end

  test "what the phone says" do
    assert Codec.decode(0x0012, <<0, 1, 5::little-32, 100::little-32>>) == {:update_start, 5, 100}
    assert Codec.decode(0x0012, <<0, 1>>) == {:update_start, 0, 0}
    assert Codec.decode(0x0012, <<0, 2>>) == :update_complete
    assert Codec.decode(0x0012, <<0, 3>>) == :update_failed
    assert Codec.decode(0x0012, <<0, 11>>) == :update_status_request
    assert Codec.decode(0xBEEF, <<1, 100::32, 1, 0>>) == {:put_init, 100, 1, {:offset, 0}}
    assert Codec.decode(0xBEEF, <<1, 100::32, 3, 0, 0xBE4354EF::32, 9::32>>) == {:put_init, 100, 3, {:offset, 9}}
    assert Codec.encode({:update_started, :started}) == {0x0012, <<0, 10, 1>>}
    assert {0x0012, <<0, 12, _::binary-size(18)>>} = Codec.encode(:update_status)
  end

  test "firmware and resources, installed at the end, then complete" do
    {fw, update} = object(Update.new(8, Flash), 1, "abcd")
    assert Update.percent(update) == 50
    {res, update} = object(update, 3, "efgh")
    assert Update.percent(update) == 100
    assert Update.takes?({:put_install, fw}, update)
    refute_received {:flash, :finish}

    assert {[{:put_response, :ack, ^fw}, {:put_response, :ack, ^res}, nil], %{status: :restarting}} =
             run([{:put_install, fw}, {:put_install, res}, :update_complete], update)

    assert_received {:flash, :finish}
  end

  test "a firmware alone" do
    {fw, update} = object(Update.new(4, Flash), 1, "abcd")
    assert {_, %{status: :restarting}} = run([{:put_install, fw}, :update_complete], update)
  end

  test "complete without an installed firmware changes nothing" do
    {_, not_installed} = object(Update.new(4, Flash), 1, "abcd")
    {res, update} = object(Update.new(4, Flash), 3, "abcd")
    {_, only_resources} = Update.step({:put_install, res}, update)

    for update <- [Update.new(4, Flash), not_installed, only_resources] do
      assert {nil, %{status: :failed}} = Update.step(:update_complete, update)
    end

    refute_received {:flash, :finish}
  end

  test "a firmware that fails its check is refused and the update is over" do
    Process.put({:commit, 7}, {:error, -84})
    {nil, update} = Update.step({:put_init, 4, 1, {:offset, 0}}, Update.new(4, Flash))
    {{_, :ack, cookie}, update} = Update.step({:sandos_fw, :erased}, update)
    assert {{:put_response, :nack, ^cookie}, update} = Update.step({:put_commit, cookie, 7}, update)
    assert update.status == :failed
    assert_received {:flash, :abort}
    assert {{:put_response, :nack, 0}, ^update} = Update.step({:put_install, cookie}, update)
    assert {nil, ^update} = Update.step(:update_complete, update)
    refute_received {:flash, :finish}
  end

  test "refused: a recovery firmware, going on in the middle, no room, a failed erase" do
    new = Update.new(4, Flash)
    assert {{_, :nack, 0}, %{status: :failed}} = Update.step({:put_init, 4, 2, {:offset, 0}}, new)
    assert {{_, :nack, 0}, %{status: :failed}} = Update.step({:put_init, 4, 1, {:offset, 2}}, new)
    Process.put({:start, :firmware, 9}, {:error, -27})
    assert {{_, :nack, 0}, %{status: :failed}} = Update.step({:put_init, 9, 1, {:offset, 0}}, new)
    {nil, erasing} = Update.step({:put_init, 4, 1, {:offset, 0}}, new)
    assert {{_, :nack, _}, %{status: :failed}} = Update.step({:sandos_fw, {:error, -5}}, erasing)
  end

  test "a file sent meanwhile is not the update's" do
    {_, update} = object(Update.new(4, Flash), 1, "abcd")
    refute Update.takes?({:put_init, 4, 6, {:filename, "Elixir.A.avm"}}, update)
    refute Update.takes?({:put_data, 12_345_678, "a"}, update)
    refute Update.takes?({:put_data, 1, "a"}, nil)
    assert Update.takes?({:put_init, 4, 1, {:offset, 0}}, nil)
  end

  test "the phone gone in the middle" do
    {_, update} = object(Update.new(4, Flash), 1, "abcd")
    assert {nil, %{status: :failed}} = Update.stop(update, :disconnected)
    assert_received {:flash, :abort}
  end

  test "the screen says how far it is" do
    size = {200, 228}
    text = fn status -> for {:text, _, _, _, text, _, _, _} <- UpdateScreen.draw(status, size), do: text end
    assert "42%" in text.(42)
    assert "Restarting" in text.(:restarting)
    assert "Update failed" in text.(:failed)
    assert {:ok, 42} = UpdateScreen.handle_input({:button, :select, :pressed}, 42)
    assert {:ok, 42} = UpdateScreen.handle_back(42)
    assert :close = UpdateScreen.handle_back(:failed)
  end
end
