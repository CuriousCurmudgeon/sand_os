# Changes to AtomVM

The firmware builds libAtomVM and the Elixir/Erlang libraries from the
submodule `third_party/atomvm`: branch **`pebble_atomvm`** of
[our fork](https://github.com/CuriousCurmudgeon/AtomVM), based on AtomVM `main`
at `3a9ea46b`. After changing it, run `tools/deps.sh`, or
`ninja -C third_party/atomvm/build`: the system pack is assembled from
`build/libs/*.avm` there. How to record a new commit:
[building.md](building.md#8-moving-to-another-pebbleos-or-atomvm).

Each change is meant to go upstream. None is specific to PebbleOS.

| Commit | What | Why we hit it |
|---|---|---|
| `cd915cd3` | Fix leaks: import table entries, copied atom names, `binary_to_atom` buffers (on every call) | VM heap tracing across a GlobalContext's life (erlang_tests runner) |
| `6bc04b65` | `process_flag(max_heap_size, Size)`, with a test | Per-app heap limits from inside a `GenServer.init/1` |
| `a82800ab`…`24087183` (merged in `925fe5a3`) | exavmlib: `Process`, `Map`, `Enum`, `String` (new), `Integer`, `Keyword` functions. estdlib: `erlang:send/3`, `get_keys`, `maps:intersect`. Fixes: stepped ranges, cancelable `send_after` timers. | Idiomatic Elixir did not run. Done by a delegated agent on branch `exavmlib-gaps`, reviewed by running its tests and our system on it. |
| `0a91b298` | Timer list sorted by deadline | Timers expiring together fired in insertion order |
| `d656db4b` | `timer_manager`: one sorted queue instead of a process per timer | Timers measured from their process's start; worst lateness went from 19–46 ms to 1 ms on the emulator |
| `00b4814e` | A process out of memory no longer aborts the VM when it has monitors or links, with a test | An app that reached its limit restarted the watch |

Known differences of the new `String` from Elixir's: it works on code points
(not graphemes), case conversion is ASCII only, and there are no regexes.
`String.replace_suffix` and friends are still missing; `:erlang.phash2`
does not exist on AtomVM.

Still open: `estdlib`'s `lists:sort/2` treats the comparison function
differently from OTP (stable only with strict comparisons). Enum works around
it; worth raising upstream.
