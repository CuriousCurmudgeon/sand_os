defmodule SandOS.Power.Battery do
  @moduledoc """
  State of charge from the battery voltage alone, by interpolating an
  open-circuit voltage curve. Only for boards without a fuel gauge
  (`:sandos_power.charge/0`), such as the emulator: the voltage rises as soon as
  a charger is connected, and sags under load.

  The curve is a typical single-cell Li-po one, not the Pebble Time 2's,
  whose battery charges to 4350 mV.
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
