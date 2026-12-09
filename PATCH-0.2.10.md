# v0.2.10 candidate: native package resource build

The v0.2.9 installed crash occurred after activation and before the first rendering callback (XAML DLL, 0xC000027B). The installed inventory contained LightShift.pri but no package resources.pri. The package was generated from an unpackaged project. The missing package-specific resource map is a strong hypothesis, not a dump-confirmed root cause.

Changes:
- Retain v0.2.9 UI and functional engine, including the unpackaged app PRI copy fix.
- Build a clean MSIX-enabled UI project with SDK packaging targets; no manual resource re-indexing of the portable output.
- Include independently published Worker as a secondary payload; verify startup entry and actual payload. This packaging strategy needs Windows verification; Microsoft documents single-project MSIX limitations for multiple executable projects.
- Validate actual package resources.pri, package identity map, App.xbf, icon alpha and all 28 altform candidates. Fail instead of publishing a shell-only PRI.
- Sign candidate and optionally install and execute packaged smoke; promote final file only after pass. Failure leaves candidate installed for inspection.
- Report unavailable process exit code as unknown; do not coerce null to zero.

Run `powershell -ExecutionPolicy Bypass -File .\build-msix.ps1 -InstallAndTest`. Existing candidate can be tested via `-TestCandidate`. Plain build without this switch does not install or promote a verified package. The earlier `-SkipBuild` workflow is intentionally no longer supported.

Static checks only in the generation environment. SDK build, package deployment, shell appearance and live integration require Windows. See `dist\.native-msix-x64\native-msix.binlog`, `package-resources.xml`, and `dist\test-reports`.
