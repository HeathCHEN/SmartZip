using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow : Window
    {
        private readonly Action<string[]> send;
        private readonly Dictionary<string, Control> fields = new Dictionary<string, Control>();
        private readonly Dictionary<string, RuleField> rules = new Dictionary<string, RuleField>();
        private readonly Dictionary<string, CheckBox[]> menus = new Dictionary<string, CheckBox[]>();
        private readonly Dictionary<string, Button> optionalButtons = new Dictionary<string, Button>();
        private readonly List<SettingsPage> pages = new List<SettingsPage>();
        private readonly Grid body = new Grid();
        private readonly Grid pageHost = new Grid();
        private readonly Border windowOutline = new Border();
        private IntPtr windowHandle;
        private readonly TextBlock status = Text("");
        private Border statusCard;
        private readonly TextBlock version = Text("");
        private readonly TextBlock buildTime = Text("");
        private TextBlock homeUpdateStatus;
        private TextBlock aboutUpdateStatus;
        private Button homeUpdateButton;
        private Button aboutCheckUpdateButton;
        private bool updateAvailable;
        private readonly DataGrid logTable = new DataGrid();
        private readonly TextBox logDetail = new TextBox();
        private readonly Grid logPane = new Grid();
        private readonly RowDefinition detailRow = new RowDefinition();
        private Border detailCard;
        private string logGeneration = "";
        private bool updatingLogs;
        private string[] searchTerms = new string[0];
        private string parentFolder = "";

        internal string ExitCommand { get; private set; }

        internal SettingsWindow(Action<string[]> send)
        {
            this.send = send;
            Title = "SmartZip 设置";
            FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI");
            FontSize = 14;
            UseLayoutRounding = true;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            Rect workArea = SystemParameters.WorkArea;
            DpiScale dpi = VisualTreeHelper.GetDpi(this);
            MinWidth = Math.Min(700, workArea.Width);
            MinHeight = Math.Min(420, workArea.Height);
            Width = Math.Min(1496 / dpi.DpiScaleX, workArea.Width);
            Height = Math.Min(1076 / dpi.DpiScaleY, workArea.Height);
            Background = Brush("Canvas");
            Foreground = Brush("Ink");
            ExitCommand = "close";
            WindowStyle = WindowStyle.None;
            WindowChrome.SetWindowChrome(this, new WindowChrome {
                CaptionHeight = 46, GlassFrameThickness = new Thickness(1),
                ResizeBorderThickness = SystemParameters.WindowResizeBorderThickness,
                UseAeroCaptionButtons = false, CornerRadius = new CornerRadius(8)
            });

            var shell = new Grid();
            shell.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(194) });
            shell.ColumnDefinitions.Add(new ColumnDefinition());
            shell.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            shell.RowDefinitions.Add(new RowDefinition());
            Content = shell;

            var rightPane = new Grid();
            rightPane.RowDefinitions.Add(new RowDefinition());
            rightPane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetColumn(rightPane, 1);
            Grid.SetRow(rightPane, 1);
            body.IsEnabled = false;
            var content = new DockPanel();
            status.Foreground = Brush("Muted");
            statusCard = Card(status);
            statusCard.Padding = new Thickness(10, 7, 10, 7);
            statusCard.Margin = new Thickness(20, 3, 21, 6);
            statusCard.MaxWidth = 1040;
            statusCard.Visibility = Visibility.Collapsed;
            AutomationProperties.SetName(statusCard, "操作状态");
            DockPanel.SetDock(statusCard, Dock.Top);
            content.Children.Add(statusCard);
            content.Children.Add(pageHost);
            body.Children.Add(content);
            rightPane.Children.Add(body);

            var pin = new ToggleButton {
                Content = "置顶", HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, 21, 12),
                Style = (Style)Application.Current.FindResource("PinButton")
            };
            pin.SetBinding(ToggleButton.IsCheckedProperty, new Binding("Topmost") { Source = this, Mode = BindingMode.TwoWay });
            Grid.SetRow(pin, 1);
            rightPane.Children.Add(pin);
            shell.Children.Add(rightPane);

            BuildPages();
            pages.Insert(0, new SettingsPage("主页", "", "\uE80F", BuildHome()));
            AddNavigation(shell);
            AddTitleBar(shell);
            ConfigureAutoSave();

            windowOutline.Style = (Style)Application.Current.FindResource("WindowOutline");
            Grid.SetRowSpan(windowOutline, shell.RowDefinitions.Count);
            Grid.SetColumnSpan(windowOutline, shell.ColumnDefinitions.Count);
            Panel.SetZIndex(windowOutline, 1);
            shell.Children.Add(windowOutline);
            SourceInitialized += (sender, args) => ConfigureNativeFrame();

            AllowDrop = true;
            PreviewDragOver += (sender, args) =>
            {
                args.Effects = body.IsEnabled && args.Data.GetDataPresent(DataFormats.FileDrop)
                    ? DragDropEffects.Copy : DragDropEffects.None;
                args.Handled = true;
            };
            PreviewDrop += (sender, args) =>
            {
                if (body.IsEnabled && args.Data.GetDataPresent(DataFormats.FileDrop))
                    SendAfterSaving(new[] { "drop" }.Concat((string[])args.Data.GetData(DataFormats.FileDrop)).ToArray());
                args.Handled = true;
            };
            KeyDown += (sender, args) =>
            {
                if (args.Key == Key.Escape)
                    Close();
            };
        }

        private enum DwmAttribute
        {
            WindowCornerPreference = 33,
            BorderColor = 34,
            SystemBackdropType = 38
        }

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, DwmAttribute attribute, ref int value, int size);

        private void ConfigureNativeFrame()
        {
            windowHandle = new WindowInteropHelper(this).Handle;
            int rounded = 2;
            DwmSetWindowAttribute(windowHandle, DwmAttribute.WindowCornerPreference, ref rounded, sizeof(int));
            UpdateNativeBorder();

            int mica = 2;
            if (DwmSetWindowAttribute(windowHandle, DwmAttribute.SystemBackdropType, ref mica, sizeof(int)) == 0)
            {
                WindowChrome.GetWindowChrome(this).GlassFrameThickness = WindowChrome.GlassFrameCompleteThickness;
                Background = Brushes.Transparent;
            }
        }

        protected override void OnPropertyChanged(DependencyPropertyChangedEventArgs args)
        {
            base.OnPropertyChanged(args);
            if (args.Property == TopmostProperty && windowHandle != IntPtr.Zero)
                UpdateNativeBorder();
        }

        private void UpdateNativeBorder()
        {
            var color = ((SolidColorBrush)Brush(Topmost ? "PinAccent" : "WindowFrame")).Color;
            int colorRef = color.R | (color.G << 8) | (color.B << 16);
            windowOutline.Tag = DwmSetWindowAttribute(windowHandle, DwmAttribute.BorderColor, ref colorRef, sizeof(int)) == 0;
        }

        private void BuildPages()
        {
            AddPage("常规", "解压设置", "\uE713",
                Section("路径",
                    PathField("zipDir", "7-Zip 路径", "%SmartZipDir% 表示 SmartZip 所在文件夹。", Folder),
                    PathField("targetDir", "解压路径", "留空时解压到当前文件夹。", Folder)),
                Section("解压行为",
                    Check("nesting", "解压嵌套压缩包", "只针对单文件，解压成功后删除嵌套压缩包。"),
                    Check("nestingMuilt", "解压嵌套文件夹", "只检查第一层文件夹。"),
                    Check("delSource", "解压后删除源文件", "整个处理流程成功后才删除。"),
                    Check("delWhenHasPass", "仅删除包含密码的源文件", "可单独启用。发生错误、跳过或复制问题时保留源文件。"),
                    Check("resultNotify", "显示解压结果通知"),
                    Check("openFolderAfter", "解压完成后打开所在文件夹", "启用复制且成功时，打开复制去向。")));
            AddPage("复制结果", "解压设置", "\uE8C8",
                Section("复制解压结果",
                    Check("copyTo", "解压后复制到文件夹"),
                    PathField("copyToDir", "复制到", "文件夹不存在时会自动创建。支持 %SmartZipDir%。", Folder),
                    Check("delAfterCopy", "复制成功后删除解压产物", "仅删除本次产物，保留源压缩包。"),
                    Check("copyCancelCleanup", "取消复制时清理目的地", "清理本次已复制的文件。被覆盖的原有文件无法恢复。")));
            passwordPage = Page("密码库", BuildPasswordLibrary());
            pages.Add(new SettingsPage("密码库", "解压设置", "\uE72E", passwordPage));

            AddPage("排除与重命名", "文件处理", "\uE8B7",
                RuleSection("排除与删除",
                    RuleList("excludeExt", "排除后缀名", "跳过此后缀的文件。"),
                    RuleList("excludeName", "排除文件名", "跳过名称包含此文字的文件。"),
                    RuleList("deleteExp", "删除正则", "解压后删除匹配的文件。")),
                RuleSection("重命名",
                    RuleList("renameExt", "改名后缀名", "替换文件后缀。", true),
                    RuleList("renameName", "改名文件名", "替换文件名中的匹配文字。", true),
                    RuleList("renameExp", "改名正则", "用正则表达式查找并替换文件名。", true)));
            AddPage("备用工具", "文件处理", "\uE90F",
                Section("备用解压工具",
                    Check("bsdtarFallback", "7-Zip 失败时尝试 bsdtar / libarchive"),
                    PathField("bsdtarExe", "bsdtar 路径", "留空时优先使用随包附带的 tar.exe，再尝试系统 tar.exe。", Executable),
                    Check("winrarFallback", "7-Zip 和 bsdtar 失败时尝试 WinRAR"),
                    PathField("winrarDir", "WinRAR 路径", "留空时自动查找。支持 %SmartZipDir%。", Executable, Folder)),
                Section("乱码处理",
                    Check("mojibakeFix", "检测到乱码时打开日文乱码处理软件"),
                    PathField("mojibakeExe", "乱码处理软件", "支持填写程序或文件夹。", Executable, Folder)));
            AddPage("压缩格式", "文件处理", "\uE7B8",
                RuleList("ext", "格式", "这些后缀可打开或解压。", collapseLongList: true),
                RuleList("extExp", "格式正则", "识别符合正则表达式的后缀。", collapseLongList: true),
                RuleList("extForOpen", "打开格式", "这些后缀可作为压缩包打开。", collapseLongList: true));

            var debugLog = Button("查看调试日志", () => Send("open", "debug"));
            var commandLog = Button("查看命令行日志", () => Send("open", "command"));
            optionalButtons.Add("debug", debugLog);
            optionalButtons.Add("command", commandLog);
            debugLog.Visibility = commandLog.Visibility = Visibility.Collapsed;
            AddPage("任务与调试", "运行与日志", "\uE756",
                Section("任务运行",
                    Check("partSkip", "跳过非首卷分卷压缩包"),
                    Number("successPercent", "判定成功百分比", 100, "解压大小达到该比例时视为成功。"),
                    Number("hideRunSize", "隐藏运行阈值（MB）", 3600, "源文件小于该值时隐藏运行。"),
                    Number("parallel", "同时解压数", 64, "0 表示全部同时启动。")),
                Section("调试",
                    Check("cmdLog", "记录命令行调试日志"),
                    Number("logLevel", "调试等级", 5, "0 关闭，1 删除，2 重命名，3 命令行错误，4 命令行正确，5 其他。"),
                    Check("test", "启用测试中的功能"),
                    ButtonRow(Button("打开配置文件", () => SendAfterSaving("open", "ini")), debugLog, commandLog)));
            pages.Add(new SettingsPage("日志", "运行与日志", "\uE9D5", Page("日志", BuildLog())));

            AddPage("关联", "资源管理器", "\uE71B",
                MenuSection("context", "右键菜单"),
                MenuSection("sendto", "发送到菜单"));
            AddPage("自定义", "资源管理器", "\uE70F",
                Section("图标和参数",
                    PathField("icon", "图标路径", "留空时使用默认图标。支持 %SmartZipDir%。", IconFile),
                    TextField("openAdd", "打开时的压缩参数", "打开非压缩包时传给 7-Zip 的参数。请保留文件名和引号。"),
                    TextField("add", "压缩参数", "可以修改扩展名。请保留文件名和引号。")),
                Section("菜单名称",
                    Hint("修改名称前，先在「关联」页关闭旧菜单项的开关并重新注册。"),
                    TextField("openZipName", "打开压缩包"),
                    TextField("unZipName", "智能解压"),
                    TextField("addZipName", "压缩"),
                    TextField("unZipCPName", "指定编码解压"),
                    TextField("panelName", "控制面板")));

            var link = new Hyperlink(new Run("GitHub 项目")) {
                NavigateUri = new Uri("https://github.com/HeathCHEN/SmartZip")
            };
            link.RequestNavigate += (sender, args) => { Send("open", "github"); args.Handled = true; };
            var linkText = new TextBlock { Margin = new Thickness(0, 6, 0, 0) };
            linkText.Inlines.Add(link);
            aboutUpdateStatus = Hint("尚未检查更新");
            aboutCheckUpdateButton = Button("检查更新", () => Send("check-update"));
            pages.Add(new SettingsPage("新增内容", "", "\uE789", ScrollablePage("新增内容", releaseNotes), true));
            pages.Add(new SettingsPage("关于", "", "\uE946", ScrollablePage("关于",
                Section("版本", version, buildTime, linkText),
                Section("更新",
                    Check("autoUpdate", "启动时自动检查更新"),
                    aboutUpdateStatus, ButtonRow(aboutCheckUpdateButton)),
                Section("配置",
                    ButtonRow(Button("重新读取配置", () => { ExitCommand = "reload"; Close(); }, "保存当前设置并重新启动 SmartZip")))), true));
        }

        private FrameworkElement BuildLog()
        {
            logPane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            logPane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            logPane.RowDefinitions.Add(detailRow);

            var search = new TextBox { MinWidth = 142 };
            AutomationProperties.SetName(search, "搜索日志");
            search.ToolTip = "按路径、文件名或时间搜索。多个关键词以空格分隔。";
            search.TextChanged += (sender, args) =>
            {
                searchTerms = search.Text.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
                if (logTable.ItemsSource != null)
                    CollectionViewSource.GetDefaultView(logTable.ItemsSource).Refresh();
            };
            var limit = CreateNumber("logMax", 9999, "保留最近的日志条数。");
            limit.Width = 104;
            AutomationProperties.SetName(limit, "保留条数");
            var toolbar = ButtonRow(Button("清除筛选", () => search.Clear()),
                Button("清空日志", () => Send("clear-log")),
                Button("打开日志文件", () => Send("open", "log")));
            toolbar.Children.Insert(0, LabeledTool("保留条数", limit));
            toolbar.Children.Insert(1, LabeledTool("搜索", search));
            logPane.Children.Add(toolbar);

            logTable.AutoGenerateColumns = false;
            logTable.IsReadOnly = true;
            logTable.SelectionMode = DataGridSelectionMode.Single;
            logTable.SelectionUnit = DataGridSelectionUnit.FullRow;
            logTable.HeadersVisibility = DataGridHeadersVisibility.Column;
            logTable.CanUserAddRows = false;
            logTable.CanUserResizeRows = false;
            logTable.Style = (Style)Application.Current.FindResource("LogTable");
            logTable.Columns.Add(new DataGridTextColumn {
                Header = "时间", Binding = new Binding("Time"), Width = DataGridLength.Auto,
                ElementStyle = (Style)Application.Current.FindResource("LogTimeText")
            });
            logTable.Columns.Add(new DataGridTextColumn {
                Header = "文件", Binding = new Binding("File"), Width = new DataGridLength(1, DataGridLengthUnitType.Star), MinWidth = 90,
                ElementStyle = (Style)Application.Current.FindResource("LogFileText")
            });
            logTable.Columns.Add(new DataGridTextColumn {
                Header = "结果", Binding = new Binding("Result"), Width = DataGridLength.Auto,
                ElementStyle = (Style)Application.Current.FindResource("LogResultText")
            });
            AutomationProperties.SetName(logTable, "解压日志");
            logTable.SelectionChanged += (sender, args) => SelectLog();
            var tableCard = Card(logTable, "Surface");
            tableCard.Padding = new Thickness(7);
            Grid.SetRow(tableCard, 1);
            logPane.Children.Add(tableCard);

            logDetail.IsReadOnly = true;
            logDetail.Style = (Style)Application.Current.FindResource("BareTextBox");
            logDetail.TextWrapping = TextWrapping.Wrap;
            logDetail.VerticalContentAlignment = VerticalAlignment.Stretch;
            logDetail.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            logDetail.BorderThickness = new Thickness(0);
            AutomationProperties.SetName(logDetail, "日志明细");
            var detailContent = new DockPanel();
            var detailHeading = Text("明细", 15, FontWeights.SemiBold);
            detailHeading.Margin = new Thickness(12, 8, 0, 2);
            DockPanel.SetDock(detailHeading, Dock.Top);
            detailContent.Children.Add(detailHeading);
            detailContent.Children.Add(logDetail);
            detailCard = Card(detailContent, "Surface");
            detailCard.Margin = new Thickness(0, 10, 0, 0);
            Grid.SetRow(detailCard, 2);
            logPane.Children.Add(detailCard);
            SelectLog();
            return logPane;
        }

        private void AddPage(string title, string group, string glyph, params FrameworkElement[] content)
        {
            pages.Add(new SettingsPage(title, group, glyph, ScrollablePage(title, content)));
        }

        private static FrameworkElement ScrollablePage(string title, params FrameworkElement[] content)
        {
            var sections = new StackPanel { Margin = new Thickness(0, 0, 8, 0) };
            foreach (var section in content)
                sections.Children.Add(section);
            var scroll = new ScrollViewer {
                Content = sections, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
            };
            AutomationProperties.SetName(scroll, title + "设置");
            return Page(title, scroll);
        }

        private static FrameworkElement Page(string title, FrameworkElement content)
        {
            var page = new DockPanel { Margin = new Thickness(20, 3, 21, 12), MaxWidth = 1040 };
            var header = Text(title, 28);
            header.Margin = new Thickness(0, 0, 0, 13);
            DockPanel.SetDock(header, Dock.Top);
            page.Children.Add(header);
            page.Children.Add(content);
            return page;
        }

        private static FrameworkElement Section(string title, params FrameworkElement[] content)
        {
            var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 13) };
            var heading = Text(title, 16, FontWeights.SemiBold);
            heading.Margin = new Thickness(0, 0, 0, 7);
            heading.Tag = "section";
            AutomationProperties.SetName(heading, title);
            stack.Children.Add(heading);
            stack.Children.Add(Card(SettingRows(content)));
            return stack;
        }

        private static FrameworkElement SettingRows(params FrameworkElement[] content)
        {
            var rows = new StackPanel();
            for (int i = 0; i < content.Length; i++)
            {
                rows.Children.Add(new Border {
                    Padding = new Thickness(13, 6, 13, 6),
                    BorderBrush = Brush("Line"), BorderThickness = new Thickness(0, i == 0 ? 0 : 1, 0, 0),
                    Child = content[i]
                });
            }
            return rows;
        }

        private FrameworkElement MenuSection(string key, string heading)
        {
            var switchStyle = (Style)Application.Current.FindResource("ToggleSwitch");
            var choices = Enumerable.Range(0, 5).Select(i => new CheckBox { Style = switchStyle }).ToArray();
            menus.Add(key, choices);
            var register = Button("注册" + heading, () => SendAfterSaving(new[] { "register", key }
                .Concat(choices.Select(choice => choice.IsChecked == true ? "1" : "0")).ToArray()));
            return Section(heading, choices.Cast<FrameworkElement>().Concat(new[] { ButtonRow(register) }).ToArray());
        }

        private FrameworkElement Check(string key, string label, string tip = null)
        {
            var check = new CheckBox { Content = Text(label), ToolTip = tip };
            check.Style = (Style)Application.Current.FindResource("ToggleSwitch");
            AutomationProperties.SetName(check, label);
            fields.Add(key, check);
            return check;
        }

        private FrameworkElement TextField(string key, string label, string tip = null)
        {
            var input = new TextBox { ToolTip = tip };
            fields.Add(key, input);
            return Row(label, input);
        }

        private FrameworkElement PathField(string key, string label, string tip, params string[] pickers)
        {
            var input = new TextBox { ToolTip = tip };
            fields.Add(key, input);
            return Row(label, input, pickers.Select(picker => Button(picker, () => BrowsePath(key, input, picker))).ToArray());
        }

        private FrameworkElement Number(string key, string label, int max, string tip)
        {
            var input = CreateNumber(key, max, tip);
            input.Width = 104;
            input.HorizontalAlignment = HorizontalAlignment.Left;
            return Row(label, input);
        }

        private TextBox CreateNumber(string key, int max, string tip)
        {
            var input = new TextBox { ToolTip = tip, Tag = max };
            fields.Add(key, input);
            input.PreviewTextInput += (sender, args) => args.Handled = args.Text.Any(c => c < '0' || c > '9');
            return input;
        }

        private static FrameworkElement Row(string label, FrameworkElement input, params Button[] tools)
        {
            var layout = new Grid();
            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(144) });
            layout.ColumnDefinitions.Add(new ColumnDefinition());
            var title = Text(label);
            title.VerticalAlignment = VerticalAlignment.Center;
            title.Margin = new Thickness(0, 0, 10, 0);
            layout.Children.Add(title);
            AutomationProperties.SetName(input, label);
            var controls = new DockPanel();
            foreach (Button tool in tools.Reverse())
            {
                DockPanel.SetDock(tool, Dock.Right);
                tool.Margin = new Thickness(6, 0, 0, 0);
                AutomationProperties.SetName(tool, label + " · " + tool.Content);
                controls.Children.Add(tool);
            }
            controls.Children.Add(input);
            Grid.SetColumn(controls, 1);
            layout.Children.Add(controls);
            return layout;
        }

        private static WrapPanel ButtonRow(params Button[] buttons)
        {
            var row = new WrapPanel();
            foreach (var button in buttons)
            {
                button.Margin = new Thickness(0, 0, 6, 6);
                row.Children.Add(button);
            }
            return row;
        }

        private static FrameworkElement LabeledTool(string label, Control field)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 8, 6) };
            var text = Text(label);
            text.Margin = new Thickness(0, 0, 6, 0);
            text.VerticalAlignment = VerticalAlignment.Center;
            row.Children.Add(text);
            row.Children.Add(field);
            return row;
        }

        private static Button Button(string label, Action click, string tip = null)
        {
            var button = new Button { Content = label, ToolTip = tip, Margin = new Thickness(6, 0, 0, 0) };
            button.Click += (sender, args) => click();
            return button;
        }

        private static Brush Brush(string key) { return (Brush)Application.Current.FindResource(key); }

        private static TextBlock Text(string text, double size = 14, FontWeight? weight = null)
        {
            return new TextBlock { Text = text, FontSize = size, FontWeight = weight ?? FontWeights.Normal, TextWrapping = TextWrapping.Wrap };
        }

        private static TextBlock Hint(string text)
        {
            var hint = Text(text, 13);
            hint.Foreground = Brush("Muted");
            return hint;
        }

        private const string Folder = "选文件夹";
        private const string Executable = "选程序";
        private const string IconFile = "选图标";

        private void BrowsePath(string key, TextBox input, string picker)
        {
            if (picker == Folder)
            {
                using (var dialog = new Forms.FolderBrowserDialog { Description = "选择文件夹" })
                {
                    string current = input.Text.Replace("%SmartZipDir%", parentFolder);
                    if (System.IO.Directory.Exists(current))
                        dialog.SelectedPath = current;
                    if (dialog.ShowDialog(new DialogOwner(this)) == Forms.DialogResult.OK)
                        input.Text = StoredPath(key, dialog.SelectedPath);
                }
                return;
            }
            var file = new OpenFileDialog {
                Filter = picker == IconFile ? "图标或程序|*.ico;*.exe"
                    : key == "winrarDir" ? "WinRAR|WinRAR.exe" : "程序|*.exe"
            };
            if (file.ShowDialog(this) == true)
                input.Text = StoredPath(key, file.FileName);
        }

        private string StoredPath(string key, string path)
        {
            string prefix = parentFolder + "\\";
            return key == "mojibakeExe" && path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)
                ? "%SmartZipDir%" + path.Substring(parentFolder.Length) : path;
        }

        internal void Receive(string[] data)
        {
            switch (data[0])
            {
                case "setting":
                    Control control;
                    if (fields.TryGetValue(data[1], out control))
                    {
                        var check = control as CheckBox;
                        if (check != null)
                        {
                            check.IsChecked = data[2] == "1";
                            savedFields[data[1]] = check.IsChecked == true ? "1" : "0";
                        }
                        else
                        {
                            ((TextBox)control).Text = data[2];
                            savedFields[data[1]] = data[2];
                        }
                    }
                    break;
                case "rules":
                    if (data[1] == "password")
                    {
                        LoadPasswordList(data);
                        break;
                    }
                    var field = rules[data[1]];
                    for (int i = 2; i < data.Length; i += 2)
                        field.Append(data[i]);
                    break;
                case "menu":
                    for (int i = 0; i < 5; i++)
                        menus[data[1]][i].IsChecked = data[i + 2] == "1";
                    break;
                case "menu-labels":
                    foreach (var group in menus.Values)
                        for (int i = 0; i < group.Length; i++)
                        {
                            group[i].Content = Text(data[i + 1]);
                            AutomationProperties.SetName(group[i], data[i + 1]);
                        }
                    break;
                case "meta":
                    version.Text = "SmartZip " + data[1];
                    homeVersion.Text = "当前版本 " + data[1];
                    buildTime.Text = "修改时间 " + data[2];
                    parentFolder = data[3].TrimEnd('\\');
                    optionalButtons["debug"].Visibility = data[4] == "1" ? Visibility.Visible : Visibility.Collapsed;
                    optionalButtons["command"].Visibility = data[5] == "1" ? Visibility.Visible : Visibility.Collapsed;
                    PopulateReleaseNotes(data[1]);
                    break;
                case "update-status":
                    SetUpdateStatus(data[1], data[2], data[3]);
                    break;
                case "ready":
                    foreach (var rule in rules)
                        savedRules.Add(rule.Key, rule.Value.Items.Select(entry => entry.Value).ToArray());
                    settingsReady = body.IsEnabled = true;
                    break;
                case "logs":
                    LoadLogs(data);
                    break;
                case "detail":
                    var row = logTable.SelectedItem as LogRow;
                    if (row != null && data[1] == logGeneration && data[2] == row.Index)
                        logDetail.Text = data[3];
                    break;
                case "import-preview":
                    if (MessageBox.Show(this, "请确认首行文字显示正常。首行用于校验编码，导入会从第二行开始。\n\n" + data[1],
                        "导入密码", MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) == MessageBoxResult.Yes)
                        Send("confirm-import");
                    else
                        CompletePasswordWrite();
                    break;
                case "passwords-changed":
                    LoadPasswordList(data);
                    CompletePasswordWrite();
                    break;
                case "password-error":
                    MessageBox.Show(this, data[1], "密码库", MessageBoxButton.OK, MessageBoxImage.Warning);
                    CompletePasswordWrite();
                    break;
                case "saved":
                    CompleteSave();
                    break;
                case "save-error":
                    SaveFailed(data[1]);
                    break;
                case "status":
                    SetStatus(data[1]);
                    break;
                case "notice":
                    MessageBox.Show(this, data[1], "SmartZip", MessageBoxButton.OK, MessageBoxImage.Information);
                    break;
                case "error":
                    MessageBox.Show(this, data[1], "SmartZip", MessageBoxButton.OK, MessageBoxImage.Error);
                    break;
            }
        }

        private void SetUpdateStatus(string state, string latestVersion, string detail)
        {
            updateAvailable = state == "available";
            string text;
            switch (state)
            {
                case "checking": text = "正在检查更新…"; break;
                case "latest": text = "已是最新版本"; break;
                case "available":
                    text = "可更新至 " + latestVersion;
                    if (detail.Length > 0)
                        text += " · " + detail;
                    break;
                case "installing": text = "正在启动更新…"; break;
                case "unavailable": text = detail; break;
                default: text = "检查更新失败"; break;
            }

            homeUpdateStatus.Text = aboutUpdateStatus.Text = text;
            homeUpdateStatus.ToolTip = aboutUpdateStatus.ToolTip = state == "error" ? detail : null;
            homeUpdateButton.Content = updateAvailable ? "立即更新" : "检查更新";
            if (updateAvailable)
                homeUpdateButton.Style = (Style)Application.Current.FindResource("PrimaryButton");
            else
                homeUpdateButton.ClearValue(StyleProperty);
            homeUpdateButton.Visibility = updateAvailable || state == "error" ? Visibility.Visible : Visibility.Collapsed;
            aboutCheckUpdateButton.IsEnabled = state != "checking" && state != "installing" && state != "unavailable";
        }

        private void LoadLogs(string[] data)
        {
            logGeneration = data[1];
            var selected = logTable.SelectedItem as LogRow;
            var rows = new List<LogRow>();
            for (int i = 2; i < data.Length; i += 3)
                rows.Add(new LogRow { Index = (rows.Count + 1).ToString(CultureInfo.InvariantCulture),
                    Time = data[i], File = data[i + 1], Result = data[i + 2] });
            var view = CollectionViewSource.GetDefaultView(rows);
            view.Filter = value =>
            {
                var row = (LogRow)value;
                string text = row.Time + " " + row.File;
                return searchTerms.All(term => text.IndexOf(term, StringComparison.OrdinalIgnoreCase) >= 0);
            };
            updatingLogs = true;
            logTable.ItemsSource = view;
            if (selected != null)
                logTable.SelectedItem = view.Cast<LogRow>().FirstOrDefault(row => row.Time == selected.Time && row.File == selected.File);
            updatingLogs = false;
            SelectLog();
        }

        private void SelectLog()
        {
            if (updatingLogs)
                return;
            var row = logTable.SelectedItem as LogRow;
            detailRow.Height = row == null ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
            detailCard.Visibility = row == null ? Visibility.Collapsed : Visibility.Visible;
            logDetail.Clear();
            if (row != null)
                Send("detail", logGeneration, row.Index);
        }

        private void SetStatus(string text)
        {
            status.Text = text;
            statusCard.Visibility = text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        }

        internal void Disconnect()
        {
            ExitCommand = null;
            saveTimer.Stop();
            allowClose = true;
            Close();
        }

        private void Send(params string[] values) { send(values); }

        private sealed class DialogOwner : Forms.IWin32Window
        {
            internal DialogOwner(Window window) { Handle = new System.Windows.Interop.WindowInteropHelper(window).Handle; }
            public IntPtr Handle { get; private set; }
        }

        private sealed class LogRow
        {
            internal string Index;
            public string Time { get; set; }
            public string File { get; set; }
            public string Result { get; set; }
        }

    }
}
