defmodule SandOS.Settings do
  @moduledoc """
  What the user can set, from a list of choices each. Kept across reboots in
  `SandOS.Storage`; read from memory, so `get/1` can be called at any time,
  also from `render/1`. `SandOS.Settings.App` is the screen for it.
  """
  use GenServer

  # {key, label, choices, default}, choices being {value, label}
  @settings [
    {:clock, "Time", [{:h24, "24 h"}, {:h12, "12 h"}], :h24},
    {:battery, "Battery", [{:low, "When low"}, {:always, "Always"}, {:never, "Never"}], :low},
    # Percent. 45 as PebbleOS's own firmware on the Pebble Time 2.
    {:brightness, "Backlight",
     [{10, "10%"}, {25, "25%"}, {45, "45%"}, {70, "70%"}, {100, "100%"}], 45},
    {:light_ms, "Light for", [{3000, "3 s"}, {5000, "5 s"}, {8000, "8 s"}], 3000},
    {:shake_light, "Shake light", [{true, "On"}, {false, "Off"}], true},
    # The motor's strength in percent, as PebbleOS's own firmware.
    {:vibration, "Vibration", [{100, "Strong"}, {60, "Medium"}, {40, "Soft"}, {0, "Off"}], 100}
  ]

  def start_link(_), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "All settings, as `{key, label, choices, default}`."
  def all, do: @settings

  def get(key) do
    case :ets.lookup(__MODULE__, key) do
      [{_, value}] -> value
      [] -> default(key)
    end
  end

  def put(key, value), do: GenServer.call(__MODULE__, {:put, key, value})

  @doc "The choice after `value`, back to the first after the last."
  def next(key, value) do
    values = for {v, _} <- choices(key), do: v
    index = Enum.find_index(values, fn v -> v == value end) || -1
    Enum.at(values, rem(index + 1, length(values)))
  end

  @doc "How a choice reads."
  def label(key, value) do
    case List.keyfind(choices(key), value, 0) do
      {_, label} -> label
      nil -> ""
    end
  end

  @doc "`value` if it is a choice, else the default: an older version may have kept another."
  def valid(key, value), do: if(List.keymember?(choices(key), value, 0), do: value, else: default(key))

  defp choices(key), do: elem(List.keyfind(@settings, key, 0), 2)
  defp default(key), do: elem(List.keyfind(@settings, key, 0), 3)

  @impl true
  def init(_) do
    :ets.new(__MODULE__, [:named_table, :protected, :set])

    for {key, _, _, default} <- @settings do
      :ets.insert(__MODULE__, {key, valid(key, SandOS.Storage.get({:setting, key}, default))})
    end

    {:ok, nil}
  end

  @impl true
  def handle_call({:put, key, value}, _from, state) do
    value = valid(key, value)
    :ets.insert(__MODULE__, {key, value})
    SandOS.Storage.put({:setting, key}, value)
    {:reply, :ok, state}
  end
end
