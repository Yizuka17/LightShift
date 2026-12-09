# LightShift 0.2.5

Cumulative patch for 0.2.2/0.2.3 (not 0.2.0 alone). Includes the 0.2.4 navigation workaround: replaces NavigationView with two RadioButtons and direct page visibility. Removes the failing SelectedItem setter.

Shell assets are indexed from a separate ShellAssets directory and the existing root PRI only, avoiding duplicate SDK resource indexing. The original publish output is untouched. The packager checks all 28 unplated variants in the new PRI dump; it stops rather than silently packaging without them. The source and generated icons must have transparency. Existing ADM ICO is used for the window.

Run without -SkipBuild:

```powershell
.\build-msix.ps1
Add-AppxPackage .\dist\msix\LightShift_0.2.5.0_x64.msix
```

Unpin and repin the app if Windows retains the old taskbar icon. Static review only: no Windows compiler, MakePri or shell runtime available here. PRI merge and runtime success are not yet verified.
