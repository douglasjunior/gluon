# 0054 — The bridge stays until every game process has exited

- Status: Accepted
- Date: 2026-12-13

## Context and Problem Statement

`gluon_bridge.exe` writes `HKCU\Software\Valve\Steam\ActiveProcess\pid` with its own process id and starts the game
([ADR 0025](0025-own-steam-integration.md)). It waited only for the process it started. Many games start through a
launcher that starts the game and exits. Sniper Elite 4's `Launcher\SniperElite4.exe` is the only Steam launch option:
PLAY starts `bin\SniperElite4_DX11.exe` and the launcher exits, so the bridge exited with it and the pid it had written
named a dead process. The game then failed within seconds: `SteamAPI_Init() failed; SteamAPI_IsSteamRunning() failed`
and "unable to locate a running instance of Steam", because `steam_api` opens the process `ActiveProcess\pid` names.
Gotham Knights and Sniper Elite 5 start the same way. Games that run without a launcher were not affected.

## Considered Options

- **A. Wait for every process of the prefix, like Proton's `steam.exe`.** On a game run it calls
  `NtSetInformationProcess(ProcessWineMakeProcessSystem)` on itself; Wine then does not count it among the processes
  that keep the session alive and returns an event that is signalled when all other (non-system) processes have exited.
  `steam.exe` waits on that event instead of on its child (`steam_helper/steam.c`, `main`). The pinned CodeWeavers Wine
  implements the information class (`dlls/ntdll/unix/process.c`, `ProcessWineMakeProcessSystem`).
- **B. Poll the process list from the bridge.** Rejected: it duplicates what wineserver already knows and misses a
  process started between two polls.
- **C. Make the launcher's child the pid that `ActiveProcess` names.** Rejected: the launcher exits just as well, and the
  pid would still be dead.

## Decision Outcome

Chosen option: "A". After it starts the game, the bridge makes itself a system process and waits on the returned
event, and then returns the exit code of the process it started (`GetExitCodeProcess`), as before. If Wine refuses the
request, or the wait on the event fails, the bridge reports it on stderr and waits for the process it started, as it
did.

What the event is, in the pinned Wine's `server/process.c`: `make_process_system` marks the bridge as a system process
(so it no longer counts in `user_processes`) and returns a handle to `shutdown_event`. It is not signalled when the
last game process exits. `process_died` (and `make_process_system` itself, when no other user process is left) starts
a timer of `master_socket_timeout` (3 seconds, `server/main.c`) once `user_processes` reaches zero, and
`server_shutdown_timeout` sets `shutdown_event` when that timer fires (stage 1, "signal system processes to exit").
Steam therefore sees the run end about 3 seconds after the last game process exits, not at that moment; a process
started inside that window cancels the timer (`user_processes++` in the process creation path), so a launcher that
starts the game does not end the wait. This depends on wineserver's idle shutdown: with a persistent wineserver
(`wineserver -p`, which makes the timeout infinite) nothing ever sets the event and the bridge would wait forever.
Gluon never starts wineserver with `-p`, and a user who does so by hand (or a future change that does) breaks this
decision.

Proton also waits on `PROTON_STEAM_EXE_RESTART_APP`, an event a game can signal to have `steam.exe` start the game
again. Nothing in Gluon signals or reads it, and Steam's `steam_api` restart request goes through `lsteamclient`, which
does not use it; it is not part of this decision.

The pinned Wine's `ProcessWineMakeProcessSystem` also closes the descriptor named by `WINE_WAIT_CHILD_PIPE`, which
CodeWeavers' `wine` wrapper script uses to wait for all children of a run. Gluon starts Wine itself and nothing in the
launcher, the bridge or the runtime sets that variable, so the code path does nothing here.

### Consequences

- Good: `ActiveProcess\pid` names a live process while any game process lives, which is what `steam_api` assumes and
  what Proton provides; launcher-based games reach `SteamAPI_Init`.
- Good: the run lasts while any process of the prefix does, so Steam sees the game as running while a game started by
  a launcher plays.
- Bad: Steam sees the run end a few seconds late (the idle timeout above).
- Bad: a background process of the prefix that never exits (a helper a game leaves running) keeps the run, and so the
  game in Steam, alive. Proton has the same behavior.
- Bad: the run's exit code is still the code of the first process, not of the game that a launcher started.
- Tested by the smoke item "ActiveProcess's pid lives until the game started by a launcher exits", which also checks that
  the run reports the launcher's exit code. Through Steam, Sniper Elite 5 starts through a launcher and plays; the state
  of the games that need this is in [STATUS.md](../STATUS.md) and [GAMES.md](../GAMES.md).

## More Information

Proton `steam_helper/steam.c` (`main`), Wine `dlls/ntdll/unix/process.c` (`ProcessWineMakeProcessSystem`) and
`server/process.c` (`make_process_system`, `process_died`, `server_shutdown_timeout`), `server/main.c`
(`master_socket_timeout`), [ARCHITECTURE.md](../ARCHITECTURE.md).
