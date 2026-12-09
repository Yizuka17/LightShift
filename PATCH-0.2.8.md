# v0.2.8 diagnostic patch

Not a confirmed crash fix. The reported 0xC000027B is a stowed exception; inspect original startup stages and the Application event. Reference: https://github.com/microsoft/WindowsAppSDK/issues/6720 (reported for a different SDK version). The new MSBuild target explicitly copies and hashes the generated application PRI; it does not use MakePri or change WinUI's resource map. If PRI generation is missing, the build stops with a specific error. The original functional test gate remains mandatory by default.

Run `./inspect-crash.ps1` against an existing report before rebuilding if desired. Then `./regression-smoke.ps1` (clean UI build). If that fails, run `./regression-smoke.ps1 -SkipBuild -SafeUi` for a comparison with optional styles and Mica disabled. Safe mode passing is not a normal-mode PASS. Do not package until the normal regression passes. Then `./build-msix.ps1` and install 0.2.8.0. No change to shell icon indexing.

If the cause remains unclear: with WinDbg installed use the published exe and `--smoke-test`; on the crash `.load pde`, `!pde.dse` and `!analyze -v`. Or use Sysinternals ProcDump `procdump64.exe -ma -e -x <existing-dump-directory> <published-exe> --smoke-test`. Close any previously running LightShift UI first. A full dump may contain private process memory: inspect locally, share only the relevant text stack, not the full dump. No automated debugger install or changes to machine-wide crash settings.

Statically inspected only; no Windows runtime or PowerShell available in the build environment.
