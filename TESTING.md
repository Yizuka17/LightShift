# LightShift — regression and live integration

Run from the repository root on Windows 11 with .NET 8 SDK and Windows App SDK build prerequisites. Use an interactive desktop; close competing automatic theme tools. Do not publish personal test reports or local settings.

## Core and UI regression

```powershell
dotnet run --project .\Tests\LightShift.Tests.csproj
powershell -NoProfile -ExecutionPolicy Bypass -File .\regression-smoke.ps1
```

The smoke test builds UI and Worker, runs Core tests, checks isolated UI and Worker behavior, visible UI Automation controls and responsiveness. -SkipBuild reuses binaries; -Installed checks the installed package. -SafeUi is diagnostic only; a PASS in safe mode does not imply a normal UI PASS. -NoScreenshot avoids a diagnostic screenshot. Smoke settings and logs are isolated; normal theme, cursor, startup and location permission are not modified by the smoke test.

## MSIX gate

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-msix.ps1 -InstallAndTest
```

Close UI and Worker before building. Use -TestCandidate to test an already-built candidate; do not rebuild a package with the same installed version and different bytes. Only a successful packaged smoke gate produces a verified release artifact. Installation requires certificate trust and dependencies.

## Live integration

After installing the package, run the current integration script:

```powershell
.\integration-live-repeat.ps1 -NightLightOnly -Rounds 10 -NightLightIdleSeconds 320
.\integration-live-repeat.ps1 -Rounds 5 -FreshLocation -SampleResume -VisualChecks
```

Run each only after the preceding command succeeds. These tests modify actual Windows personalization and Night Light temporarily; the script attempts to restore original settings afterward. Approve location access if prompted. Resume and visual checks require manual actions. Event delivery must be confirmed by a fresh registry-notification log entry on the same Worker; a timeout-only change is not a passing event test. Idle observation checks the healthy 300000 ms wait policy and later event delivery. CPU and memory samples are not a power measurement.

To test location alone:

```powershell
.\integration-live-repeat.ps1 -LocationOnly
```

This separately checks fresh API acquisition, saved coordinates/schedule and actual Worker theme output. A previously saved coordinate is not a passing acquisition result.

For login startup, enable startup in the UI, save, sign out and sign in, then without opening LightShift run:

```powershell
.\integration-live-repeat.ps1 -AfterLogin
```

Startup can be delayed. Check sleep/wake across a real scheduled transition separately; a same-PID resume observation is not proof of this case. Verify actual pointer appearance, shell icon, and OS settings links manually.

## Reports

Reports are stored in dist/test-reports/ (including live-results.json, nightlight-repeat-summary.json, location-result.json and Worker logs where applicable). Check FAIL, SKIP and OBSERVED individually; an isolated smoke PASS or exit code zero is not proof of full live validation. Logs and screenshots can contain personal information.
