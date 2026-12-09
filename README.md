# LightShift

轻量 Windows 11 深浅色切换器 · WinUI 3 设置界面 + 独立无界面 .NET 后台。

## 构建与运行

Windows 11，Visual Studio（安装 Windows 应用 SDK / WinUI 开发组件、MSVC 和 Windows SDK），.NET 8 SDK。
在项目根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

默认 x64，生成 `dist\win-x64\LightShift.exe` 与 `Worker\LightShift.Worker.exe`。ARM64 用 `-Platform ARM64`。默认自包含部署（体积较大，不代表常驻内存大）；`-FrameworkDependent` 需要本机 .NET 8。请保留完整输出目录，不要单独移动 EXE。若已运行旧版，请先退出 UI 并关闭自动切换再构建。首次启动默认关闭自动切换，配置后勾选并保存。可直接用 Visual Studio 打开 UI/LightShift.csproj；独立构建 UI 不会复制 worker，完整运行请使用 build.ps1。

## 功能

- 位置服务：由前台 WinUI 获取 Windows 位置，缓存坐标，后台无需持续定位。移动到新城市时手动更新位置。
- 手动经纬度：本地 NOAA 近似算法计算太阳升落，东经/北纬为正。按 Windows 时区显示，支持极昼极夜、跨日及夏令时。两个日出日落选项均为白天浅色、夜间深色。
- 跟随 Windows 夜间模式：跟随实际开启/关闭状态（包含计划和手动切换），不修改 Night Light 本身。设置页跳转 `ms-settings:nightlight`。
- 个性化：Windows 模式与应用模式分别支持不改、跟随、始终浅色、始终深色、反向。光标支持从已安装方案中选择浅色/深色时段的方案或不改；不额外修改辅助功能指针颜色或大小。
- 后台独立运行；关闭 UI 即释放 WinUI。MSIX 版登录启动使用 Windows StartupTask（非系统服务），可关闭。
- 日出日落采用等待下一次切换时刻；夜间模式监听 CloudStore 变更，失败时低频重试。PowerModeChanged、原生电源恢复/会话屏幕状态通知和 TimeChanged 唤醒后台重新计算；另有最长五分钟的低频兜底检查，不会主动唤醒电脑。休眠后 Windows 是否及时送达恢复事件仍需实机验证。
- 注册表只在目标值变化时写入，使用有超时的主题广播；不重启 Explorer、不强刷 DWM、不设置壁纸、不进行网络请求。系统级刷新仍有可能短暂卡顿。

## 已知限制 / 验证

当前为源码交付；生成环境是 Linux，没有 Windows SDK、.NET SDK 或 Windows 11 实机，尚未执行编译及真实系统验证。`Tests` 提供可执行的太阳计算、主题映射和 Night Light 二进制解析测试；build.ps1 会在编译前执行。WinUI XAML 和 Windows API 仍需实机测试。Night Light CloudStore 采用未公开的 Bond CompactBinary 格式，若 Experimental 版本变更结构，程序将提示无法读取而不是猜测状态或写入 CloudStore。当前实现只支持已知结构，特殊光标方案可能需调整。

建议验证：关闭其他主题切换工具，打开任务管理器观察 Worker，关闭 UI；手动切换夜间模式；分别测试插电/电池/睡眠唤醒；开启 Energy Star X 前后比较反应；测试不同主题和光标方案。禁用本工具保留当前主题与光标，不会强行恢复默认。若需清理启动项，运行 `uninstall-startup.ps1`；配置目录 `%LOCALAPPDATA%\LightShift` 可在退出后台后手动删除。

## 技术参考

- Windows App SDK 1.8.12: https://github.com/microsoft/WindowsAppSDK/releases
- Windows 地理位置 API: https://learn.microsoft.com/en-us/windows/apps/develop/maps-and-location/get-location
- Windows Settings URI: https://learn.microsoft.com/en-us/windows/apps/develop/launch/launch-settings
- Night Light 逆向格式参考: https://github.com/kvnxiao/win-nightlight-cli/blob/main/docs/nightlight-registry-format.md
- NOAA solar calculations: https://gml.noaa.gov/grad/solcalc/calcdetails.html

## v0.2.10：SDK 原生 MSIX 构建（候选版）

保留原生 NavigationView、独立 Worker、所有现有功能及非打包 Smoke Test。此前手动将非打包发布目录封入 MSIX 的方式已停止使用。`build-msix.ps1` 在 `dist/.native-msix-x64` 中生成独立的 MSIX 项目，SDK 负责构建应用资源及图标索引。Worker 作为独立发布的附加 payload 加入包，而非第二个应用入口。包中必须同时包含应用 `resources.pri`、App.xbf 资源、Worker 及 28 个透明无底板图标变体，否则阻止签名/测试。此双进程 payload 方案仍须在 Windows SDK 实测；微软的 Single-project MSIX 不承诺支持多个独立可执行项目。

```powershell
powershell -ExecutionPolicy Bypass -File .\build-msix.ps1 -InstallAndTest
```

此命令构建、签名、安装候选包并运行安装版隔离回归测试。仅通过后才复制为 `dist\msix\LightShift_0.2.10.0_x64.msix`。同包名、同发布者，正常情况下覆盖旧版本。测试失败则保留候选包和日志供诊断，不生成已验证的发布件。若只想先编译而不升级，省略 `-InstallAndTest`；已有候选包用 `-TestCandidate` 安装并测试。不再接受旧版 `-SkipBuild`，因为非打包 EXE 不能当作正式包的输入。构建前关闭 LightShift UI 和 Worker；请确保旧 ADM 不再运行以避免后续实机主题竞争。若证书尚未受信任，先审查 `dist\msix\LightShift.cer`，自行选择在管理员 PowerShell 中导入 TrustedPeople，再执行 `-TestCandidate`。不自动修改信任存储。

需要 Visual Studio MSBuild（推荐）或支持 SDK MSIX 任务的 dotnet MSBuild、Windows SDK 及 .NET 8。脚本保存 `native-msix.binlog`、`package-resources.xml`、回归报告。首次生成 ADM 图标需要网络。本机未能执行 Windows 编译、安装或测试；透明图标最终显示、位置权限、注册表实际变更、登录及睡眠唤醒仍需实机验证。

## v0.2.2
参见 PATCH-0.2.2.md。

## v0.2.9

恢复原生 NavigationView，等待 Loaded 后再选择默认页面；标题栏融入应用背景，紧凑设置卡片，自启动使用 ToggleSwitch，保存栏固定在底部。保留实际验证过的 LightShift.pri 文件复制方法，并在 MSIX 打包前执行完整 smoke gate。

实机夜间模式、真实主题/光标注册表、后台 CPU 和内存观测：见 TESTING.md 的 live integration。真实位置授权、登录启动、物理唤醒跨时段、无底板任务栏图标仍需单独验证。不要把模拟 PASS 当作实机 PASS。

## v0.2.14 发布候选版

- 夜间模式正常事件监听下最多等待 300 秒，实际读取的数据源没有对应父键监听或读取/应用出错时 10 秒重试。保留系统恢复/配置重载唤醒。
- Worker 日志 `worker.log` / `worker.log.old`（各 256 KiB 左右）记录版本、PID、事件来源、读取源、等待策略、评估耗时和结果；不记录实际经纬度。周期协调可能检查系统设置，但未改变的注册表值不会重复写入。
- 此候选版需重新通过 Windows 实机验收；0.2.12/0.2.13 的实测结果不自动继承。参见 PATCH-0.2.14.md。
