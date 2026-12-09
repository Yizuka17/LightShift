# LightShift 0.2.2

覆盖 0.2 / 0.2.1 项目根目录的文件，运行 `powershell -ExecutionPolicy Bypass -File .\build-msix.ps1`。不要使用 `-SkipBuild`。安装 `dist\msix\LightShift_0.2.2.0_x64.msix`。同一个签名证书可覆盖升级。

- 主窗口使用原生 WinUI 3 C# 控件构建，绕过 MainWindow.InitializeComponent / XBF 解析；保留所有原设置与后台逻辑。
- 使用 ADM ICO 内部 PNG 帧（若存在）保留 alpha；添加不同大小的 unplated/lightunplated 图标，重新生成包 PRI。若原图无 alpha，会发出警告，不擅自修改原图。
- 打包前清除 bin/obj，避免旧 XBF 和旧图标。若 MakePri 失败，脚本停止而不是打出无效包。
- 运行失败时使用 diagnose-ui.ps1 获取日志；同时可在未打包目录运行 `dist\win-x64\LightShift.exe`，区分 WinUI 控件初始化与包资源问题。

当前仅做源码静态检查，未在 Windows 环境编译、执行 MakePri 或验证实际 ICO 透明度。原始堆栈只能确定 MainWindow XAML 载入失败，无法确定具体 XAML 资源或属性。
