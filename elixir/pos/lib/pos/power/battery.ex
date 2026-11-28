defmodule Pos.Power.Battery do
  @moduledoc """
  State of charge from the resting battery voltage, by interpolating an
  open-circuit voltage curve.

  The curve is a typical single-cell Li-po one. It has not been fitted to
  the Pebble Time 2's cell yet (no board defines one in PebbleOS): to do at
  M3 on hardware, or replace with PebbleOS's fuel gauge library.
  """

  # {millivolts, percent}, from full to empty.
  @ocv [
    {4200, 100},
    {4100, 92},
    {4000, 83},
    {3900, 72},
    {3800, 58},
    {3750, 48},
    {3700, 38},
    {3650, 25},
    {3600, 15},
    {3500, 6},
    {3400, 2},
    {3300, 0}
  ]

  @doc "Percent 0..100 for a resting voltage in millivolts."
  def percent(mv), do: interpolate(mv, @ocv)

  defp interpolate(mv, [{v, p} | _]) when mv >= v, do: p

  defp interpolate(mv, [{v_hi, p_hi}, {v_lo, p_lo} = lo | rest]) do
    if mv >= v_lo do
      p_lo + div((mv - v_lo) * (p_hi - p_lo) + div(v_hi - v_lo, 2), v_hi - v_lo)
    else
      interpolate(mv, [lo | rest])
    end
  end

  defp interpolate(_mv, [{_v, p}]), do: p
end
