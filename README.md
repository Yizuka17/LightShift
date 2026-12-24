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
- Windows 与应用模式独立配置：不改、跟随、始终浅色、始终深色、反向。桌面壁纸独立跟随计划；光标的跟随及反向模式读取 Windows 系统主题（SystemUsesLightTheme），通过注册表通知响应手动系统主题改变，与应用主题和计划时段无关。仅启用光标或固定模式时无需设置时段坐标。关闭自动切换停止 Worker。
- 桌面背景：浅色/深色照片真实缩略图、浏览和清除，支持居中、平铺、拉伸、适应、填充、跨区。图片复制至本地应用数据目录；未选择的时段保留现有壁纸，不调整适应方式。
- 独立 Worker；关闭设置界面后不驻留 WinUI，无需托盘。MSIX 登录启动使用 Windows StartupTask。
- 日出日落等待下一次切换时刻；夜间模式通过 CloudStore 注册表事件驱动，正常监听最多等待 300 秒，监听覆盖不足或读取/应用出错时 10 秒重试。电源恢复、会话屏幕状态和时间变化通知触发重新计算；不主动唤醒电脑。
- 仅在目标注册表值变化时写入，使用有超时的主题广播；不重启 Explorer、不强刷 DWM、启用壁纸功能时仅在桌面壁纸或适应方式不同的情况下调用 IDesktopWallpaper。
- Worker 日志记录版本、PID、唤醒原因、读取源、等待策略和结果，不记录经纬度；保留 worker.log 与 worker.log.old（各约 256 KiB）。

## 源码

主分支保留 C#、XAML、项目文件、MSIX 清单、图标资源及许可证，不再包含 PowerShell 构建与诊断脚本。

开发环境：Windows 11、Visual Studio（WinUI / Windows App SDK、MSVC、Windows SDK 组件）及 .NET 8 SDK。可打开 `UI/LightShift.csproj`、`Worker/LightShift.Worker.csproj` 和 `Core/LightShift.Core.csproj`。独立构建 UI 不会自动复制 Worker；Packaging 中的 MSIX 项目为打包模板，不是可独立构建的完整项目。

已发布 v0.2.15 的[完整对应源码及构建、签名、回归脚本](https://github.com/Yizuka17/LightShift/tree/af2656af9e0bec7d02d104c54809bc4d1031df97)仍可从历史提交获取；[实机测试说明](https://github.com/Yizuka17/LightShift/blob/af2656af9e0bec7d02d104c54809bc4d1031df97/TESTING.md)也保留在该提交中。当前主分支不再提供一键打包脚本。

核心回归：`dotnet run --project Tests/LightShift.Tests.csproj -c Release`。Windows 上完整构建 UI 与 Worker 并将 Worker 放在 UI 输出的 `Worker/` 子目录后，可启动 `LightShift.exe --smoke-test` 运行隔离 UI/Worker 回归；该模式不更改真实系统个性化设置。实际桌面壁纸和光标仍需在 Windows 上手动验证。

## 已知限制

v0.2.14 已进行 Windows 实机验收；v0.2.15 为后续版本号调整并通过安装版隔离回归。不同 Windows 版本上的行为仍需验证。

Night Light CloudStore 使用未公开的 Bond CompactBinary 格式，系统更新可能改变其结构。系统级主题刷新可能短暂卡顿；特殊光标方案可能需调整。禁用工具保留当前主题、光标与壁纸。旧配置的跟随光标现在跟随 Windows 实际系统主题；未配置过壁纸的旧版本默认关闭壁纸切换。实际功耗需单独测量。

## 技术参考

- Windows App SDK: https://github.com/microsoft/WindowsAppSDK/releases
- Windows 位置 API: https://learn.microsoft.com/en-us/windows/apps/develop/maps-and-location/get-location
- Windows Settings URI: https://learn.microsoft.com/en-us/windows/apps/develop/launch/launch-settings
- Night Light 格式参考: https://github.com/kvnxiao/win-nightlight-cli/blob/main/docs/nightlight-registry-format.md
- NOAA solar calculations: https://gml.noaa.gov/grad/solcalc/calcdetails.html

## 许可证

[GPL-3.0](LICENSE)。LightShift 为独立项目，与 Auto Dark Mode 无隶属关系。图标来源及第三方许可见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
