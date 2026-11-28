%% M1 smoke test: prints, spawns, uses timers and messages.
-module(hello).
-export([start/0]).

start() ->
    io:format("hello from Erlang on ~p~n", [atomvm:platform()]),
    Self = self(),
    Pids = [spawn(fun() -> receive go -> Self ! {done, N * N} end end) || N <- lists:seq(1, 10)],
    [P ! go || P <- Pids],
    Sum = collect(length(Pids), 0),
    io:format("sum of squares 1..10 = ~p~n", [Sum]),
    T0 = erlang:monotonic_time(millisecond),
    receive after 250 -> ok end,
    T1 = erlang:monotonic_time(millisecond),
    io:format("slept ~p ms~n", [T1 - T0]),
    io:format("hello done~n"),
    ok.

collect(0, Acc) -> Acc;
collect(N, Acc) -> receive {done, X} -> collect(N - 1, Acc + X) end.
