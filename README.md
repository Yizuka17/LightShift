# LightShift

轻量 Windows 11 深浅色切换器 · WinUI 3 设置界面 + 独立无界面 .NET 后台。

## 安装

从 [Releases](https://github.com/Yizuka17/LightShift/releases) 下载对应架构的 MSIX 安装包和公开签名证书（CER）。请先确认来源及证书身份。如果使用自签名证书，需要在管理员 PowerShell 中将其导入本机 TrustedPeople；安装后可以从 Windows 设置卸载应用。

```powershell
Import-Certificate -FilePath .\LightShift.cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople
Add-AppxPackage -Path .\LightShift_0.2.15.0_x64.msix
```

首次启动默认关闭自动切换；配置后启用并保存。避免与其他自动主题切换器同时运行。

## 功能

- 位置服务：由前台 WinUI 获取 Windows 位置，缓存坐标，后台无需持续定位。移动到新城市时手动更新位置。
- 手动经纬度：本地 NOAA 近似算法计算太阳升落，东经/北纬为正。按 Windows 时区显示，支持极昼极夜、跨日及夏令时。
- 跟随 Windows 夜间模式：跟随实际开启/关闭状态（包含计划和手动切换），不修改 Night Light 本身。
- Windows 与应用模式独立配置：不改、跟随、始终浅色、始终深色、反向。支持已安装的浅色/深色光标方案。
- 独立 Worker；关闭设置界面后不驻留 WinUI，无需托盘。MSIX 登录启动使用 Windows StartupTask。
- 日出日落等待下一次切换时刻；夜间模式通过 CloudStore 注册表事件驱动，正常监听最多等待 300 秒，监听覆盖不足或读取/应用出错时 10 秒重试。电源恢复、会话屏幕状态和时间变化通知触发重新计算；不主动唤醒电脑。
- 仅在目标注册表值变化时写入，使用有超时的主题广播；不重启 Explorer、不强刷 DWM、不修改壁纸。
- Worker 日志记录版本、PID、唤醒原因、读取源、等待策略和结果，不记录经纬度；保留 worker.log 与 worker.log.old（各约 256 KiB）。

## 构建与运行

需要 Windows 11、Visual Studio（WinUI / Windows App SDK、MSVC、Windows SDK 组件）及 .NET 8 SDK。

在项目根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

默认 x64，输出 dist\win-x64\LightShift.exe 与 Worker\LightShift.Worker.exe。ARM64 使用 -Platform ARM64。默认自包含部署；-FrameworkDependent 需要本机 .NET 8。保留完整输出目录，不要单独移动 EXE。也可打开 UI/LightShift.csproj，但独立构建 UI 不会复制 Worker。

### 构建 MSIX

关闭 LightShift 设置窗口及 Worker 后：

```powershell
powershell -ExecutionPolicy Bypass -File .\build-msix.ps1 -InstallAndTest
```

脚本使用 SDK 原生 MSIX 构建、签名并执行安装版隔离回归。通过后输出 dist\msix 下的发布件。省略 -InstallAndTest 可以只构建候选包；-TestCandidate 可测试已有候选包。请勿将 PFX、私钥、签名密码或个人测试报告提交至仓库。同一个 MSIX 版本不应重复发布不同内容；重新构建并安装时如遇 0x80073CFB，应提升版本号。

## 测试与限制

参见 [TESTING.md](TESTING.md)。v0.2.14 已进行 Windows 实机验收；v0.2.15 为后续版本号调整并通过安装版隔离回归。不同 Windows 版本上的行为仍需验证。

Night Light CloudStore 使用未公开的 Bond CompactBinary 格式，系统更新可能改变其结构。系统级主题刷新可能短暂卡顿；特殊光标方案可能需调整。禁用工具保留当前主题与光标。实际功耗需单独测量。

## 技术参考

- Windows App SDK: https://github.com/microsoft/WindowsAppSDK/releases
- Windows 位置 API: https://learn.microsoft.com/en-us/windows/apps/develop/maps-and-location/get-location
- Windows Settings URI: https://learn.microsoft.com/en-us/windows/apps/develop/launch/launch-settings
- Night Light 格式参考: https://github.com/kvnxiao/win-nightlight-cli/blob/main/docs/nightlight-registry-format.md
- NOAA solar calculations: https://gml.noaa.gov/grad/solcalc/calcdetails.html

## 许可证

[GPL-3.0](LICENSE)。LightShift 为独立项目，与 Auto Dark Mode 无隶属关系。图标来源及第三方许可见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
