defmodule SandOS.DisplayTest do
  # SandOS.Display against a stand-in for the display driver, which owns the
  # framebuffer during a flush: this is what the emulator does not show.
  use ExUnit.Case, async: false

  @black {:fill, 0xC0}

  setup do
    SandOS.Keep.new()
    test = self()
    {:ok, driver} = Agent.start_link(fn -> %{flushing: false, dirty: false, pid: nil, log: test} end)
    :persistent_term.put(:fake_display, driver)
    display = start_supervised!(SandOS.Display)
    :ok = SandOS.Display.set_owner(self())
    %{driver: driver, display: display}
  end

  defp flushed(%{driver: driver, display: display}) do
    Agent.update(driver, &%{&1 | flushing: false})
    send(display, {:sandos_display, :flushed})
    :sys.get_state(display)
  end

  defp draw(ctx, commands) do
    SandOS.Display.draw(commands)
    :sys.get_state(ctx.display)
  end

  test "nothing is drawn during a flush; the last full frame is after it", ctx do
    draw(ctx, [@black, :a])
    assert_received {:render, [@black, :a]}
    assert_received :flush

    draw(ctx, [@black, :b])
    draw(ctx, [@black, :c])
    refute_received {:render, _}

    flushed(ctx)
    assert_received {:render, [@black, :c]}
    refute_received {:render, _}
    assert_received :flush

    flushed(ctx)
    refute_received :flush
  end

  test "partial frames are all drawn, in order", ctx do
    draw(ctx, [@black, :a])
    draw(ctx, [:b])
    draw(ctx, [:c])
    assert_received {:render, [@black, :a]}
    refute_received {:render, _}

    flushed(ctx)
    assert {:messages, [:flush, {:render, [:b]}, {:render, [:c]}, :flush]} = Process.info(self(), :messages)
  end

  test "after a crash during a flush the owner still draws, once the flush is over", ctx do
    draw(ctx, [@black, :a])
    assert_received {:render, [@black, :a]}
    assert_received :flush
    Process.exit(ctx.display, :kill)
    assert_receive :sandos_redraw, 1000

    display = Process.whereis(SandOS.Display)
    assert display != ctx.display
    draw(%{ctx | display: display}, [@black, :b])
    refute_received {:render, _}

    # The driver tells the process that died.
    Agent.update(ctx.driver, &%{&1 | flushing: false})
    assert_receive {:render, [@black, :b]}, 1000
    assert_receive :flush
  end

  test "only the owner draws", ctx do
    :ok = SandOS.Display.set_owner(spawn(fn -> :ok end))
    draw(ctx, [@black])
    refute_received {:render, _}
  end
end
