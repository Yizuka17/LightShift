# LightShift 0.2.14 — release candidate

Base: 0.2.13. Retains the existing WinUI, MSIX exclusions, location permission and startup implementation. No GitHub action is performed.

## Wait and diagnostics

- Normal Night Light mode: read the modern/legacy CloudStore data and check that an exact parent watcher is armed for that actual source. Wait for a registry, reload, resume or time event, with a 300-second awake-time fallback. Not a wake timer.
- If the corresponding parent watch is not armed (including an ancestor-only fallback), retry in 10 seconds. Read/apply errors also retry in 10 seconds in live Night Light mode. Solar modes retain the next-event wait and five-minute maximum. Isolated test waits remain at most 1 second.
- `worker.log` records worker version/PID, previous wake cause, state changes, source, wait policy, wait duration, evaluation time and reconciliation outcome. It rotates to `worker.log.old` before the current file exceeds 256 KiB. Old log files from earlier versions may initially be larger. No latitude/longitude values are written by the new logging. `evalMs` is not end-to-end switch latency.
- New `cycle:` receipts distinguish a healthy 300000 ms scheduled wait from a 10000 ms retry. Existing `state changed:` records retain their syntax for compatibility. `outcome=reconciled` means the apply routine was called, not necessarily that registry values changed.
- The existing five-minute reconciliation checks actual settings and does not rewrite equal theme or cursor values. The app is not redesigned or migrated to another runtime.

## Windows test sequence

Close the UI and other theme-switching programs. Run each command only after the prior one passes:

```powershell
Get-Process LightShift.Worker -ErrorAction SilentlyContinue | Stop-Process
.\build-msix.ps1 -InstallAndTest
.\integration-live-repeat.ps1 -NightLightOnly -Rounds 10 -NightLightIdleSeconds 320
.\integration-live-repeat.ps1 -Rounds 5 -FreshLocation -SampleResume -VisualChecks
```

The first live run keeps the same Worker for 20 real changes, including an awake idle interval after round 1, and requires a new event-driven state-change receipt plus healthy wait receipt for every change. Events may reset the timeout; if no idle timeout is observed, the report marks this OBSERVED, not PASS. The second live run covers other modes, location consent, idle resources and disable/re-enable; resume/visual checks require manual input. Sign out/in with startup enabled and run `./integration-live-repeat.ps1 -AfterLogin` before opening LightShift. A resume observation does not prove switching across a sleep boundary. Confirm scheduled Night Light changes separately. No measurements of watts are made.

## Validation boundary

Added eight policy assertions and ten actual state-transition fixtures to the existing C# tests. Those tests run during the Windows build. Linux package checks and independent binary-fixture replay are not equivalent to a .NET compile or Windows tests. This is source only, not a verified MSIX or published release. No user logs/settings, signing keys, build outputs or test reports are included. Do not publish those files.
