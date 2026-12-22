# 0074 — An expired timer waits for one WM_PAINT at most

- Status: Proposed
- Date: 2026-12-21

## Context and Problem Statement

GTA V, GTA IV and Red Dead Redemption 2 run the Rockstar Games Launcher installer before the game. On a new prefix it
stayed on "Preparing installation" at 100% CPU forever. Its own log showed that its worker thread had finished: files,
Visual C++ redistributables, service and registry. The installer's window ends that page from a 33 ms `WM_TIMER`, and it
calls `InvalidateRect` for its status text between `BeginPaint` and `EndPaint`, so it always has a `WM_PAINT` pending.

Wine's `get_message` (`server/queue.c`) returned `WM_PAINT` before any timer, always, so that window never got its
timer. A counter in the wineserver, through Steam, showed about 450 paints per interval, a timer waiting at each one, and
no timer returned for over a minute. The code is the same in WineHQ's Wine, CodeWeavers' Wine and Proton's Wine, and a
sample window reproduces it on both variants whatever a paint costs, so the speed of FEX plays no part.

Microsoft documents `WM_PAINT` before `WM_TIMER` in the order of `GetMessage`. No source was found for what Windows does
when a window repaints without end, and Wine's own message tests (`dlls/user32/tests`) assert no order between the two.

## Considered Options

- Give every heap block of the installer a tail with a `GlobalFlag` registry key, after CodeWeavers' "always add a tail
  to heap allocs to fix Rockstar Launcher installer".
- Return expired timers before `WM_PAINT`.
- Let an expired timer wait for one `WM_PAINT`, then return it before the next one.

## Decision Outcome

Chosen option: "let an expired timer wait for one `WM_PAINT`". Through Steam on new prefixes on the `arm64` variant, the
installer hung with the heap tail key present, and the hang ended within seconds when the rule was switched on in the
running wineserver. With the rule and without the key, three first installs out of three finished within 35 seconds. The
heap tail is neither sufficient nor necessary, so Gluon does not set it.

Timers first would invert the documented order for every program and let a timer that is always due starve painting. With
the chosen rule the first `WM_PAINT` still comes first, and both kinds of message always advance:

- `get_message` marks the expired timer it would have returned when it returns a `WM_PAINT` instead. The mark is on the
  timer, so it cannot outlive a timer that was killed, set again or returned.
- Only a request that removes its message marks the timer, so a program that peeks and then removes gets the message it
  peeked.
- The timer is looked up with the request's own window and message filters, so a request that does not accept timers
  neither returns nor marks one. `WM_SYSTIMER` (caret, scroll bars) follows the same rule.

The rule is Gluon's own design. WineHQ [bug 52065](https://bugs.winehq.org/show_bug.cgi?id=52065) reports the same
symptom for this installer, with no cause found.

### Consequences

- Good: the installer ends on a new prefix, and any window that repaints without end gets its timers.
- Good: no registry key for one program.
- Bad: a program that repaints without end now gets a timer between two paints, which differs from the documented order.
- Bad: one more wineserver patch per variant to carry until upstream Wine handles the case.

## More Information

`server-timer-after-one-paint.patch` in `patches/wine-arm64` and `patches/wine-cx`; `tests/samples/paint_timer_test.c`,
which `scripts/smoke.sh` runs. Microsoft's
[GetMessage](https://learn.microsoft.com/windows/win32/api/winuser/nf-winuser-getmessage) page has the documented order.
