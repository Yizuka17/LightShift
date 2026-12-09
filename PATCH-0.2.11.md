# LightShift 0.2.11 — Night Light watcher fix candidate

Based on 0.2.10 with the previously verified 22000 SDK target correction. No UI, PRI generation, icon or package identity changes other than the version.

- The observed failure was a real Night Light off transition, a correct independent probe result, and stale Worker/theme state for 45 s. The exact mechanism of missed notification inside the installed package has not yet been established.
- Each native notification registration owns a separate event and key. Monitor modern and legacy parents, re-arm before reading; retry using an ancestor when the primary key is missing. No shared event reuse across disposed registrations. A 10 s awake fallback checks state in Night Light mode only. Unchanged plans do not reapply themes/cursors except on reload/resume or 5-minute reconciliation. No new registry virtualization exclusions.
- Log state changes, watch registration errors, wake source on apply, and errors to worker.log (bounded rotation). No raw location or account name logged. Normal startup and exit logged.
- Added three captured real binary state decoder cases; native notification tests use a unique temporary HKCU key, clean it up, and check re-arming and child replacement. Isolated UI/Worker regression retained. Live harness captures worker.log, and if the transition fails, probes explicit reload separately without converting failure to PASS.

## Windows verification

Close LightShift settings, stop its Worker, exit ADM. From the source directory:

```powershell
Get-Process LightShift.Worker -ErrorAction SilentlyContinue | Stop-Process
.\build-msix.ps1 -InstallAndTest
.\integration-full-live-auto.ps1 -NightLightOnly
```

If success, run `.\integration-full-live-auto.ps1` (and optionally `-SampleResume`). The real test changes system appearance and restores it in finally; backup files remain in the report. Inspect worker.log: `wake=registry notification` indicates an event-triggered apply; `wake=timeout` indicates fallback. If both transitions still fail, send report including worker log and timeout JSON; compare explicit reload diagnostic. The 10 s fallback is a trade-off in awake idle wake-ups; measure CPU and power before declaring energy behavior good. Windows compilation and actual packaged notification delivery have not been run in the Linux authoring environment.
