using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Automation;

namespace LightShift;

// Construct the same settings UI with WinUI 3 controls, without loading MainWindow.xbf.
public sealed partial class MainWindow
{
    StackPanel SchedulePage = null!, PersonalPage = null!, LocationPanel = null!, CoordinatePanel = null!;
    ToggleSwitch EnabledSwitch = null!;
    ToggleSwitch LoginSwitch = null!;
    RadioButton LocationRadio = null!, CoordinateRadio = null!, NightRadio = null!;
    TextBlock LocationText = null!, NightHint = null!, StatusText = null!;
    TextBox LatitudeBox = null!, LongitudeBox = null!;
    ComboBox WindowsMode = null!, AppsMode = null!, LightCursor = null!, DarkCursor = null!, CursorMode = null!, WallpaperMode = null!, WallpaperFit = null!;
    InfoBar Message = null!;
    Button SaveButton = null!;
    NavigationView Nav = null!;
    NavigationViewItem scheduleButton = null!, personalButton = null!;
    ScrollViewer PageScroll = null!;

    static void StyleIfAvailable(FrameworkElement element, string key)
    {
        if(App.SafeUi)return;
        try { if (Application.Current.Resources.ContainsKey(key) && Application.Current.Resources[key] is Style style) element.Style = style; }
        catch (Exception e) { App.Log("Optional style: " + key, e); }
    }
    static StackPanel Stack(double spacing = 8) => new() { Spacing = spacing };
    static TextBlock Text(string text, double size = 14) => new()
    {
        Text = text, FontSize = size, TextWrapping = TextWrapping.Wrap
    };
    static TextBlock Heading(string text, bool main = false)
    {
        var t = Text(text, main ? 28 : 20);
        t.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        return t;
    }
    static Border Card(params UIElement[] items)
    {
        var inner = Stack(8);
        foreach (var item in items) inner.Children.Add(item);
        var border = new Border { Child = inner, Padding = new Thickness(12), CornerRadius = new CornerRadius(8) };
        StyleIfAvailable(border, "CardBorder");
        return border;
    }
    static void Add(Panel panel, params UIElement[] elements)
    {
        foreach (var element in elements) panel.Children.Add(element);
    }
    static HyperlinkButton Link(string text, string uri)
    {
        var b = new HyperlinkButton { Content = text };
        // Avoid parsing a custom ms-settings URI through the XAML loader.
        b.Click += async (_, _) =>
        {
            try { await Windows.System.Launcher.LaunchUriAsync(new Uri(uri)); }
            catch (Exception ex) { App.Log("Launch settings " + uri, ex); }
        };
        return b;
    }
    RadioButton Radio(string content)
    {
        var r = new RadioButton { Content = content, GroupName = "Schedule" };
        r.Checked += ModeChanged;
        return r;
    }
    static ComboBox Combo(string header) => new() { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
    void BuildUi()
    {
        Title = "LightShift";
        App.Log("BuildUi: native NavigationView");
        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var titleBar = new Grid { Height = 40, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        var titleText = Text("LightShift", 13);
        titleText.Margin = new Thickness(16,0,140,0);
        titleText.VerticalAlignment = VerticalAlignment.Center;
        titleBar.Children.Add(titleText);
        root.Children.Add(titleBar);
        Nav = new NavigationView { PaneDisplayMode = NavigationViewPaneDisplayMode.Left,
            OpenPaneLength = 180, IsPaneOpen = true, IsPaneToggleButtonVisible = false,
            IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed,
            IsSettingsVisible = false, IsTitleBarAutoPaddingEnabled = false };
        scheduleButton = new NavigationViewItem { Content = "时间", Tag = "schedule", Icon = new SymbolIcon(Symbol.Clock) };
        personalButton = new NavigationViewItem { Content = "个性化", Tag = "personal", Icon = new SymbolIcon(Symbol.Setting) };
        Nav.MenuItems.Add(scheduleButton); Nav.MenuItems.Add(personalButton);
        var body = new Grid();
        body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var grid = new Grid { Padding = new Thickness(24,16,24,16), MaxWidth = 820 };
        PageScroll = new ScrollViewer { Content = grid, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        body.Children.Add(PageScroll);
        Nav.Content = body;
        Grid.SetRow(Nav,1); root.Children.Add(Nav);

        App.Log("BuildUi: schedule");
        SchedulePage = Stack(10);
        EnabledSwitch = new ToggleSwitch { Header = "自动切换", OnContent = "开", OffContent = "关" };
        LoginSwitch = new ToggleSwitch { Header = "开机自启动（登录 Windows 时仅启动后台）", OnContent = "开", OffContent = "关" };
        LocationRadio = Radio("从日落到日出（位置服务）");
        AutomationProperties.SetAutomationId(LocationRadio,"LightShiftLocationMode");
        CoordinateRadio = Radio("日出至日落（地理坐标）");
        NightRadio = Radio("跟随 Windows 夜间模式");
        LocationPanel = Stack(); LocationPanel.Margin = new Thickness(28,0,0,6);
        var locate = new Button { Content = "获取 / 更新位置" }; locate.Click += Locate;
        AutomationProperties.SetAutomationId(locate,"LightShiftLocate");
        LocationText = Text("");
        AutomationProperties.SetAutomationId(LocationText,"LightShiftLocationStatus");
        Add(LocationPanel, Text("使用 Windows 位置服务获取坐标，在本地计算日出与日落。"), locate, LocationText, Link("Windows 位置权限设置", "ms-settings:privacy-location"));
        CoordinatePanel = Stack(); CoordinatePanel.Margin = new Thickness(28,0,0,6);
        LatitudeBox = new TextBox { Header = "纬度", PlaceholderText = "-90 ～ 90" };
        LongitudeBox = new TextBox { Header = "经度", PlaceholderText = "-180 ～ 180" };
        Add(CoordinatePanel, Text("白天使用浅色，夜晚使用深色；经度东正西负，纬度北正南负。"), LatitudeBox, LongitudeBox);
        NightHint = Text("夜间模式开启时使用深色，关闭时使用浅色；包含系统计划及手动开关。");
        NightHint.Margin = new Thickness(28,0,0,4);
        var nightLink = Link("Windows 夜间模式设置", "ms-settings:nightlight");
        nightLink.Margin = new Thickness(28,0,0,0);
        Add(SchedulePage, Heading("时间",true), Text("自动根据一天中的时间切换深色和浅色模式。"),
            Card(EnabledSwitch, LoginSwitch, Link("Windows 启动应用设置", "ms-settings:startupapps")), Heading("切换方式"),
            Card(LocationRadio, LocationPanel, CoordinateRadio, CoordinatePanel, NightRadio, NightHint, nightLink));
        grid.Children.Add(SchedulePage);

        App.Log("BuildUi: personalization");
        PersonalPage = Stack(10); PersonalPage.Visibility = Visibility.Collapsed;
        WindowsMode = Combo("Windows 模式"); AppsMode = Combo("应用模式");
        LightCursor = Combo("浅色光标方案"); DarkCursor = Combo("深色光标方案");
        Add(PersonalPage, Heading("个性化",true), Text("分别指定 Windows、应用、光标和桌面背景的切换行为。"),
            Card(WindowsMode, Text("任务栏、开始菜单及支持系统主题的组件。"), AppsMode, Text("遵循 Windows 应用主题设置的应用。")),
            Heading("鼠标光标"), Card(CursorMode = Combo("光标切换方式"), LightCursor, DarkCursor,
            Text("跟随 Windows 当前系统主题（任务栏、开始菜单），不跟随应用主题或计划时段；可从已安装的方案中选择。"),
            Link("鼠标指针设置", "ms-settings:easeofaccess-mousepointer")),
            Heading("桌面背景"), Card(WallpaperMode = Combo("壁纸切换方式"),
            Text("跟随 Windows 当前系统主题，而不是应用主题或计划时段。未选择对应图片时保留当前壁纸。"),
            BuildWallpaperCard(false), BuildWallpaperCard(true), WallpaperFit = Combo("选择桌面图像的适应方式")));
        grid.Children.Add(PersonalPage);

        App.Log("BuildUi: footer");
        var footer = Stack(6); footer.Margin = new Thickness(24,8,24,12);
        Message = new InfoBar { IsOpen = false, IsClosable = true };
        StatusText = Text(""); SaveButton = new Button { Content = "保存并应用" };
        AutomationProperties.SetAutomationId(SaveButton,"LightShiftSave");
        StyleIfAvailable(SaveButton, "AccentButtonStyle"); SaveButton.Click += Save;
        Add(footer, Message, StatusText, SaveButton);
        Grid.SetRow(footer,1); body.Children.Add(footer);
        Nav.SelectionChanged += (_, args) => {
            if(args.SelectedItem is NavigationViewItem item) {
                Navigate(Equals(item.Tag,"personal"));
                PageScroll.ChangeView(null,0,null,true);
            }
        };
        // The previous failure happened while assigning SelectedItem before template/load.
        // Set it only after the actual items and template are loaded.
        Nav.Loaded += (_,_) => {
            if(Nav.SelectedItem is null) Nav.SelectedItem = scheduleButton;
        };
        Content = root;
        if(!App.SafeUi && Microsoft.UI.Windowing.AppWindowTitleBar.IsCustomizationSupported()) {
            ExtendsContentIntoTitleBar = true;
            SetTitleBar(titleBar);
            void UpdateCaptionColors() {
                bool dark = root.ActualTheme == ElementTheme.Dark;
                var bar = AppWindow.TitleBar;
                bar.ButtonBackgroundColor = Microsoft.UI.Colors.Transparent;
                bar.ButtonInactiveBackgroundColor = Microsoft.UI.Colors.Transparent;
                bar.ButtonForegroundColor = dark ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Black;
                bar.ButtonInactiveForegroundColor = dark ? Microsoft.UI.Colors.LightGray : Microsoft.UI.Colors.Gray;
            }
            root.ActualThemeChanged += (_,_) => UpdateCaptionColors();
            root.Loaded += (_,_) => UpdateCaptionColors();
        } else titleBar.Visibility = Visibility.Collapsed;
    }
}
