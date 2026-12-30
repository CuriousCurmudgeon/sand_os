defmodule SandOS.LightTest do
  # The callbacks of SandOS.Power, called here, with a stand-in for the driver.
  use ExUnit.Case

  alias SandOS.Power

  @off %{light: :off, light_timer: nil, lux: nil}

  defp light_on(state), do: Power.handle_cast(:light_on, state) |> elem(1)
  defp tell(state, message), do: Power.handle_info(message, state) |> elem(1)
  defp lux(state, lux), do: tell(state, {:sandos_power, {:light, lux}})

  # Brightness and time are settings.
  setup do
    start_supervised!(%{id: SandOS.Settings, start: {SandOS.Settings, :start_link, [[]]}})
    :ok
  end

  test "in the dark the light goes on, and stays while asked for" do
    state = light_on(@off)
    # Off to measure: it shines into the sensor.
    assert_received {:backlight, 0}
    assert_received :measure
    refute_received {:backlight, _}
    state = lux(state, 20)
    assert_received {:backlight, 45}
    assert %{light: :on} = state = light_on(state)
    refute_received :measure
    # Again, as it may have been set to another brightness.
    assert_received {:backlight, 45}
    assert tell(state, :light_off) == %{@off | lux: 20}
    assert_received {:backlight, 0}
  end

  test "asked to, it measures again with the light on" do
    assert %{light: :on} = state = @off |> light_on() |> lux(20)
    assert_received :measure
    assert %{light: :measuring} = state = Power.handle_cast(:measure_light, state) |> elem(1)
    assert_received :measure
    # Once is enough.
    assert Power.handle_cast(:measure_light, state) == {:noreply, state}
    refute_received :measure
    # Whoever lights the screen by itself has to wait.
    assert {:reply, :measuring, ^state} = Power.handle_call(:lux, nil, state)
    assert %{light: :on, lux: 7} = state = lux(state, 7)
    assert {:reply, 7, ^state} = Power.handle_call(:lux, nil, state)
  end

  test "in daylight it stays off" do
    assert @off |> light_on() |> lux(5000) == %{@off | lux: 5000}
    refute_received {:backlight, 45}
  end

  test "a sensor that fails, is late or is missing leaves the light on" do
    assert %{light: :on} = @off |> light_on() |> lux(:undefined)
    assert_received {:backlight, 45}

    state = @off |> light_on() |> tell(:no_light)
    assert_received {:backlight, 45}
    assert_received {:backlight, 0}
    assert_received {:backlight, 0}
    # The late answer changes nothing.
    assert lux(state, 5000) == state
    refute_received {:backlight, _}

    Process.put(:sensor, {:error, -134})
    assert %{light: :on} = light_on(@off)
    assert_received {:backlight, 45}
  end
end
