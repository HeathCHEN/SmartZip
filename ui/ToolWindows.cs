using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    internal static partial class Program
    {
        [DllImport("kernel32.dll")]
        private static extern bool IsValidCodePage(uint codePage);

        private static void RunToolWindow(Application app, NamedPipeClientStream pipe, string mode, string appearance = "")
        {
            var encoding = new UnicodeEncoding(false, false);
            using (var reader = new StreamReader(pipe, encoding, false, 4096, true))
            using (var writer = new StreamWriter(pipe, encoding, 4096, true) { AutoFlush = true, NewLine = "\n" })
            {
                var initial = ReadFields(reader);
                if (initial == null)
                    return;
                // 预览和工具对话框都跟随设置里的外观；在构造控件前覆盖画刷，
                // 避免先用浅色渲染再切换成夜间。
                SettingsTheme.SetMode(SettingsTheme.ParseMode(appearance));
                SettingsTheme.Apply(app, SettingsTheme.EffectiveDark);
                if (mode == "preview")
                {
                    var preview = new PreviewWindow(initial.Skip(1), values =>
                    {
                        try { writer.WriteLine(Encode(values)); }
                        catch (IOException) { }
                    });
                    Localization.Attach(preview.Window);
                    StartToolReader(reader, preview.Window, preview.Receive);
                    app.Run(preview.Window);
                    return;
                }

                app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
                string[] result;
                switch (mode)
                {
                    case "password":
                        string password = ShowPasswordPrompt(initial[1], initial[2], null, window => StartToolReader(reader, window, null));
                        result = password == null ? null : new[] { "ok", password };
                        break;
                    case "codepage":
                        result = ShowCodePagePrompt(initial.Skip(1), window => StartToolReader(reader, window, null));
                        break;
                    default:
                        throw new InvalidOperationException("不支持此窗口。");
                }
                writer.WriteLine(Encode(result ?? new[] { "cancel" }));
            }
        }

        private static string[] ReadFields(StreamReader reader)
        {
            string line = reader.ReadLine();
            return line == null ? null : line.Split('\t').Select(Decode).ToArray();
        }

        private static void StartToolReader(StreamReader reader, Window window, Action<string[]> receive)
        {
            var worker = new Thread(() =>
            {
                try
                {
                    string[] fields;
                    while ((fields = ReadFields(reader)) != null && !window.Dispatcher.HasShutdownStarted)
                    {
                        if (receive == null)
                            continue;
                        var message = fields;
                        window.Dispatcher.BeginInvoke(new Action(() => receive(message)));
                    }
                }
                catch (IOException) { }
                catch (ObjectDisposedException) { }
                finally
                {
                    if (!window.Dispatcher.HasShutdownStarted)
                        window.Dispatcher.BeginInvoke(new Action(() => { if (window.IsVisible) window.Close(); }));
                }
            }) { IsBackground = true };
            worker.Start();
        }

        private static ThemedWindowFrame ToolWindow(string title, double width, bool resizable = false, bool windowButtons = false, bool showInTaskbar = false)
        {
            return SettingsBackdrop.Create(null, title, width, resizable, windowButtons, showInTaskbar);
        }

        private static Brush ToolBrush(string name) { return (Brush)Application.Current.FindResource(name); }

        private static Button ToolButton(string label, Action click, bool primary = false)
        {
            var button = new Button { Content = label };
            if (primary)
                button.Style = (Style)Application.Current.FindResource("PrimaryButton");
            button.Click += (sender, args) => click();
            return button;
        }

        private static TextBlock ToolText(string value, double size = 14)
        {
            return new TextBlock { Text = value, FontSize = size, TextWrapping = TextWrapping.Wrap };
        }

        private static StackPanel ToolActions(params Button[] buttons)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            foreach (var button in buttons)
            {
                button.Margin = new Thickness(6, 0, 0, 0);
                row.Children.Add(button);
            }
            return row;
        }

        private static void PrepareToolDialog(ThemedWindowFrame frame, StackPanel body, Control first, Button confirm)
        {
            var window = frame.Window;
            window.SizeToContent = SizeToContent.Height;
            confirm.IsDefault = true;
            var actions = ToolActions(new Button { Content = "取消", IsCancel = true }, confirm);
            actions.Margin = new Thickness(0, 14, 0, 0);
            body.Children.Add(actions);
            frame.Body.Content = body;
            Localization.Attach(window);
            window.Loaded += (sender, args) => Keyboard.Focus(first);
        }

        private static string ShowPasswordPrompt(string title, string description, Window owner, Action<Window> onReady = null)
        {
            title = Localization.T(title);
            description = Localization.T(description);
            var frame = SettingsBackdrop.Create(owner, title, 440, false, false, false);
            var window = frame.Window;
            var body = new StackPanel { Margin = new Thickness(18) };
            var help = ToolText(description);
            help.Foreground = ToolBrush("Muted");
            help.Margin = new Thickness(0, 0, 0, 12);
            body.Children.Add(help);
            var input = new PasswordBox { Margin = new Thickness(0, 6, 0, 0) };
            AutomationProperties.SetName(input, "密码");
            body.Children.Add(ToolText("密码"));
            body.Children.Add(input);
            var confirm = ToolButton("确定", () => window.DialogResult = true, true);
            confirm.IsEnabled = false;
            input.PasswordChanged += (sender, args) => confirm.IsEnabled = input.Password.Length != 0;
            PrepareToolDialog(frame, body, input, confirm);
            if (onReady != null)
                onReady(window);
            return window.ShowDialog() == true ? input.Password : null;
        }

        private sealed class CodePageChoice
        {
            public string Name { get; set; }
            internal string Code { get; set; }
        }

        private static string[] ShowCodePagePrompt(IEnumerable<string> saved, Action<Window> onReady)
        {
            string title = Localization.T("请选择或输入你需要的代码页");
            var presets = new[] {
                new CodePageChoice { Name = "简体中文（GBK）", Code = "936" },
                new CodePageChoice { Name = "繁体中文（大五码）", Code = "950" },
                new CodePageChoice { Name = "日文（Shift_JIS）", Code = "932" },
                new CodePageChoice { Name = "韩文（EUC-KR）", Code = "949" },
                new CodePageChoice { Name = "UTF-8 Unicode", Code = "65001" }
            };
            var custom = saved.ToList();
            var frame = SettingsBackdrop.Create(null, title, 435, false, false, false);
            var window = frame.Window;
            window.Topmost = true;
            var body = new StackPanel { Margin = new Thickness(18) };
            var choices = new ComboBox { DisplayMemberPath = "Name", Margin = new Thickness(0, 6, 0, 12) };
            TextSearch.SetTextPath(choices, "Name");
            AutomationProperties.SetName(choices, "常用代码页");
            body.Children.Add(ToolText("常用代码页"));
            body.Children.Add(choices);
            body.Children.Add(ToolText("代码页编号"));

            var input = new TextBox { VerticalAlignment = VerticalAlignment.Center };
            AutomationProperties.SetName(input, "代码页编号");
            var error = ToolText("");
            error.Foreground = ToolBrush("Validation");
            error.Margin = new Thickness(0, 6, 0, 0);
            error.Visibility = Visibility.Collapsed;
            Func<bool> validate = () =>
            {
                uint value;
                bool valid = uint.TryParse(input.Text, out value) && IsValidCodePage(value);
                error.Text = valid ? "" : "请输入有效的代码页编号，例如 936。";
                error.Visibility = valid ? Visibility.Collapsed : Visibility.Visible;
                return valid;
            };
            Action<string> refresh = code =>
            {
                var options = presets.Concat(custom.Select(value => new CodePageChoice { Name = value, Code = value })).ToArray();
                choices.ItemsSource = options;
                choices.SelectedItem = options.FirstOrDefault(item => item.Code == code);
            };
            choices.SelectionChanged += (sender, args) =>
            {
                var selected = choices.SelectedItem as CodePageChoice;
                if (selected != null)
                    input.Text = selected.Code;
            };
            var add = ToolButton("添加", () =>
            {
                if (!validate())
                    return;
                string code = uint.Parse(input.Text).ToString();
                if (!custom.Contains(code) && !presets.Any(item => item.Code == code))
                    custom.Add(code);
                refresh(code);
            });
            var delete = ToolButton("删除", () =>
            {
                if (!custom.Remove(input.Text))
                    return;
                input.Clear();
                refresh("");
            });
            delete.IsEnabled = false;
            input.TextChanged += (sender, args) =>
            {
                delete.IsEnabled = custom.Contains(input.Text);
                error.Visibility = Visibility.Collapsed;
            };
            refresh("");
            var inputRow = new DockPanel { Margin = new Thickness(0, 6, 0, 0) };
            var buttons = ToolActions(add, delete);
            DockPanel.SetDock(buttons, Dock.Right);
            inputRow.Children.Add(buttons);
            inputRow.Children.Add(input);
            body.Children.Add(inputRow);
            body.Children.Add(error);
            var help = ToolButton("其他代码页", () => Process.Start("https://learn.microsoft.com/zh-cn/windows/win32/intl/code-page-identifiers"));
            help.HorizontalAlignment = HorizontalAlignment.Left;
            help.Margin = new Thickness(0, 10, 0, 0);
            body.Children.Add(help);
            var confirm = ToolButton("确定", () => { if (input.Text.Length == 0 || validate()) window.DialogResult = true; }, true);
            PrepareToolDialog(frame, body, choices, confirm);
            onReady(window);
            return window.ShowDialog() == true ? new[] { "ok", input.Text.Trim() }.Concat(custom).ToArray() : null;
        }

        private sealed class PreviewNode
        {
            internal string Id;
            internal string EntryPath;
            internal string DisplayName;
            internal string ArchivePath = "";
            internal bool IsFolder;
            internal bool IsNested;
            internal bool IsArchive;
            internal long Size;
            internal string Time = "";
            internal string Password = "";
            internal CheckBox Check;
        }

        private sealed class PreviewWindow
        {
            internal readonly Window Window;
            private readonly Action<string[]> send;
            private readonly ComboBox archive = new ComboBox();
            private readonly ComboBox view = new ComboBox();
            private readonly TextBox destination = new TextBox { IsReadOnly = true, IsTabStop = false };
            private readonly TreeView tree = new TreeView();
            private readonly Grid treeHost = new Grid();
            private readonly TextBlock summary = ToolText("");
            private readonly TextBlock detail = ToolText("", 13);
            private readonly TextBlock hint = ToolText("", 13);
            private readonly Dictionary<string, TreeViewItem> nodes = new Dictionary<string, TreeViewItem>();
            private readonly Button unlock;
            private readonly Button extract;
            private readonly Button extractFile;
            private readonly Button previewInner;
            private readonly Button openFile;
            private readonly TextBlock fileStatus = ToolText("", 13);
            private readonly TextBlock embeddedStatus = ToolText("", 13);
            // 加密包自动取密码：进行中只显示状态与取消；密码库全部不命中后才出现手动输入入口。
            private readonly StackPanel passwordRow = new StackPanel {
                Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 8)
            };
            private readonly TextBlock passwordHint = ToolText("", 13);
            private readonly Button inputPassword;
            private readonly Button cancelPassword;
            // 文件列表右侧的成功密码标签：点击复制，短暂显示「已复制」反馈；不写日志/配置。
            private readonly Button passwordTag = new Button {
                Style = (Style)Application.Current.FindResource("IconButton"),
                Height = 24, MinHeight = 24, Padding = new Thickness(9, 0, 9, 0),
                FontSize = 12, MaxWidth = 320,
                Margin = new Thickness(0, 5, 24, 0),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                Visibility = Visibility.Collapsed
            };
            private readonly DispatcherTimer passwordTagTimer = new DispatcherTimer();
            private string foundPassword = "";
            private string foundPasswordSource = "";
            private string foundPasswordScope = "";
            private bool loadingSelection;
            private bool loading;
            private bool fileActionPending;
            private bool batchPending;
            private PreviewNode selectedNode;
            private readonly TextBox searchBox = new TextBox {
                Width = 190, VerticalAlignment = VerticalAlignment.Center,
                ToolTip = "按名称搜索已加载的条目"
            };
            private readonly HashSet<PreviewNode> checkedNodes = new HashSet<PreviewNode>();
            private readonly Dictionary<Button, string> inlinePasswordTags = new Dictionary<Button, string>();
            private Button extractChecked;
            private Button selectAll;
            private Button clearChecked;

            internal PreviewWindow(IEnumerable<string> archives, Action<string[]> send)
            {
                this.send = send;
                var frame = ToolWindow("SmartZip - 解压前预览", 680, true, true, true);
                Window = frame.Window;
                Window.Height = 625;
                Window.MinWidth = 555;
                Window.MinHeight = 465;
                var layout = new DockPanel { Margin = new Thickness(18) };
                var header = new StackPanel();
                var title = ToolText("解压前预览", 24);
                title.FontWeight = FontWeights.SemiBold;
                header.Children.Add(title);
                summary.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
                archive.ItemsSource = archives.ToArray();
                archive.SelectedIndex = 0;
                archive.Margin = new Thickness(0, 8, 0, 8);
                AutomationProperties.SetName(archive, "压缩包");
                header.Children.Add(archive);
                header.Children.Add(summary);
                detail.Margin = new Thickness(0, 4, 0, 10);
                detail.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                header.Children.Add(detail);

                // 自动尝试密码时只显示非阻塞进度和取消；只有密码库全部失败后才出现手动输入入口，
                // 不再让主人在「用密码库试」和「输入密码」之间做选择。
                passwordHint.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                passwordHint.VerticalAlignment = VerticalAlignment.Center;
                passwordHint.Margin = new Thickness(0, 0, 8, 0);
                AutomationProperties.SetAutomationId(passwordHint, "PreviewPasswordStatus");
                inputPassword = ToolButton("输入密码", () => send(new[] { "ask-password" }));
                cancelPassword = ToolButton("取消尝试", () =>
                {
                    passwordHint.Text = "正在取消密码库尝试…";
                    send(new[] { "cancel-password" });
                });
                inputPassword.Margin = new Thickness(6, 0, 0, 0);
                cancelPassword.Margin = new Thickness(6, 0, 0, 0);
                passwordRow.Children.Add(passwordHint);
                passwordRow.Children.Add(inputPassword);
                passwordRow.Children.Add(cancelPassword);
                passwordRow.Visibility = Visibility.Collapsed;
                cancelPassword.Visibility = Visibility.Collapsed;
                header.Children.Add(passwordRow);

                view.ItemsSource = new[] { "预计解压结构", "包内目录", "上次实际结果" };
                view.SelectedIndex = 0;
                view.MinWidth = 152;
                view.Margin = new Thickness(0, 0, 10, 0);
                AutomationProperties.SetName(view, "目录视图");
                AutomationProperties.SetName(destination, "目标路径");
                var pathRow = new DockPanel { Margin = new Thickness(0, 0, 0, 10) };
                DockPanel.SetDock(view, Dock.Left);
                pathRow.Children.Add(view);
                pathRow.Children.Add(destination);
                header.Children.Add(pathRow);

                AutomationProperties.SetName(searchBox, "搜索条目");
                searchBox.TextChanged += (sender, args) => ApplyFilter();
                var searchRow = new DockPanel { Margin = new Thickness(0, 0, 0, 8), LastChildFill = true };
                var searchLabel = ToolText("搜索", 13);
                searchLabel.Foreground = ToolBrush("Muted");
                searchLabel.VerticalAlignment = VerticalAlignment.Center;
                searchLabel.Margin = new Thickness(0, 0, 6, 0);
                DockPanel.SetDock(searchLabel, Dock.Left);
                searchRow.Children.Add(searchLabel);
                DockPanel.SetDock(searchBox, Dock.Left);
                searchRow.Children.Add(searchBox);
                // 内藏识别状态沿用工具区普通文字：放在搜索框右侧，不另起状态条或占位块。
                embeddedStatus.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                embeddedStatus.Margin = new Thickness(12, 0, 0, 0);
                embeddedStatus.VerticalAlignment = VerticalAlignment.Center;
                // 状态文案现在包含候选计数与跳过原因分类，长文本不换行、在右边缘省略；
                // 完整内容仍在 ToolTip 里，不挤占搜索框/按钮/文件树。
                embeddedStatus.TextTrimming = TextTrimming.CharacterEllipsis;
                AutomationProperties.SetAutomationId(embeddedStatus, "PreviewEmbeddedStatus");
                searchRow.Children.Add(embeddedStatus);
                header.Children.Add(searchRow);

                selectAll = ToolButton("全选", () => SetAllVisibleChecks(true));
                clearChecked = ToolButton("清除选择", () => SetAllChecks(false));
                // 与右下角「智能解压」共用同一个主按钮样式（同一套配色，仅主次层级不同）。
                extractChecked = ToolButton("解压选中", ExtractChecked, true);
                extractChecked.ToolTip = "解压勾选的条目；没有勾选时解压当前选中的条目";
                extractChecked.IsEnabled = false;
                selectAll.Margin = new Thickness(0);
                clearChecked.Margin = new Thickness(6, 0, 0, 0);
                extractChecked.Margin = new Thickness(6, 0, 0, 0);
                var batchBar = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 6) };
                batchBar.Children.Add(selectAll);
                batchBar.Children.Add(clearChecked);
                batchBar.Children.Add(extractChecked);
                header.Children.Add(batchBar);

                DockPanel.SetDock(header, Dock.Top);
                layout.Children.Add(header);

                unlock = ToolButton("输入密码预览", () =>
                {
                    string password = ShowPasswordPrompt("SmartZip - 输入密码", "请输入压缩包密码以查看目录。", Window);
                    if (password != null)
                    {
                        StartLoading();
                        send(new[] { "unlock", password });
                    }
                });
                extract = ToolButton("智能解压", Extract, true);
                extractFile = ToolButton("解压此文件", () => SendFile("extract-file", selectedNode));
                previewInner = ToolButton("预览内层", () => SendExpand(selectedNode));
                openFile = ToolButton("直接打开", () => SendFile("open-file", selectedNode));
                extractFile.IsEnabled = previewInner.IsEnabled = openFile.IsEnabled = false;
                extractFile.SetResourceReference(Control.ForegroundProperty, "Ink");
                previewInner.SetResourceReference(Control.ForegroundProperty, "Ink");
                openFile.SetResourceReference(Control.ForegroundProperty, "Ink");
                var actions = ToolActions(extract, ToolButton("关闭", Window.Close));
                var fileActions = ToolActions(extractFile, previewInner, openFile);
                var fileBar = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
                fileStatus.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                fileStatus.VerticalAlignment = VerticalAlignment.Center;
                fileStatus.Text = "单击文件后可单独解压或直接打开";
                DockPanel.SetDock(fileActions, Dock.Right);
                fileBar.Children.Add(fileActions);
                fileBar.Children.Add(fileStatus);
                DockPanel.SetDock(fileBar, Dock.Top);
                var footer = new DockPanel { Margin = new Thickness(0, 8, 0, 0) };
                hint.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                hint.Margin = new Thickness(0, 0, 0, 8);
                DockPanel.SetDock(hint, Dock.Top);
                footer.Children.Add(hint);
                DockPanel.SetDock(unlock, Dock.Left);
                footer.Children.Add(unlock);
                footer.Children.Add(actions);
                DockPanel.SetDock(footer, Dock.Bottom);
                layout.Children.Add(footer);
                layout.Children.Add(fileBar);

                // 文件树外面套一层和设置窗口卡片同款的面板：1px 边框、圆角 8、同样的 Surface 底色。
                // 树本身改成透明无边框，并按圆角裁切，选中/悬停和滚动条都不会把四角画成直角。
                tree.Background = Brushes.Transparent;
                tree.BorderThickness = new Thickness(0);
                tree.SetResourceReference(Control.ForegroundProperty, "Ink");
                var treePanel = new Border {
                    BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8),
                    SnapsToDevicePixels = true, Child = tree
                };
                treePanel.SetResourceReference(Border.BackgroundProperty, "Surface");
                treePanel.SetResourceReference(Border.BorderBrushProperty, "Line");
                // 内圈半径 = 圆角 8 - 1px 边框；尺寸变化时重算，滚动条和行高亮都被裁在圆角里。
                tree.SizeChanged += (sender, args) =>
                {
                    tree.Clip = args.NewSize.Width > 0 && args.NewSize.Height > 0
                        ? new RectangleGeometry(new Rect(args.NewSize), 7, 7) : null;
                };
                // 让 Tab 能顺序走到目录里的圆形勾选框；整棵树仍然是一组，方向键行为不变。
                KeyboardNavigation.SetTabNavigation(tree, KeyboardNavigationMode.Continue);
                AutomationProperties.SetName(tree, "压缩包目录");
                // 密码标签叠在文件列表首行右侧空白处；没有找到密码时隐藏，不改变原有行高与按钮布局。
                AutomationProperties.SetAutomationId(passwordTag, "PreviewFoundPassword");
                Panel.SetZIndex(passwordTag, 10);
                passwordTag.Click += (sender, args) => CopyFoundPassword();
                passwordTagTimer.Interval = TimeSpan.FromMilliseconds(1800);
                passwordTagTimer.Tick += (sender, args) =>
                {
                    passwordTagTimer.Stop();
                    if (foundPassword.Length > 0)
                        RenderFoundPassword(false);
                };
                treeHost.ClipToBounds = true;
                treeHost.Children.Add(treePanel);
                treeHost.Children.Add(passwordTag);
                layout.Children.Add(treeHost);
                frame.Body.Content = layout;
                tree.Loaded += (sender, args) => PositionPasswordTag();
                tree.SizeChanged += (sender, args) => PositionPasswordTag();
                tree.ItemContainerGenerator.StatusChanged += (sender, args) => PositionPasswordTag();
                passwordTag.SizeChanged += (sender, args) => PositionPasswordTag();
                tree.AddHandler(ScrollViewer.ScrollChangedEvent, new ScrollChangedEventHandler((sender, args) => PositionPasswordTag()));
                Window.KeyDown += (sender, args) => { if (args.Key == Key.Escape && !view.IsDropDownOpen && !archive.IsDropDownOpen) Window.Close(); };
                archive.SelectionChanged += (sender, args) =>
                {
                    if (archive.SelectedIndex < 0)
                        return;
                    StartLoading();
                    send(new[] { "select", (archive.SelectedIndex + 1).ToString() });
                };
                view.SelectionChanged += (sender, args) =>
                {
                    if (!loadingSelection && view.SelectedIndex >= 0)
                        send(new[] { "view", (view.SelectedIndex + 1).ToString() });
                };
                tree.SelectedItemChanged += (sender, args) => SelectNode(args.NewValue as TreeViewItem);
                StartLoading();
            }

            private void StartLoading()
            {
                loading = true;
                fileActionPending = false;
                selectedNode = null;
                archive.IsEnabled = view.IsEnabled = extract.IsEnabled = false;
                unlock.Visibility = Visibility.Collapsed;
                summary.Text = Localization.T("正在读取压缩包目录…");
                detail.Text = hint.Text = destination.Text = "";
                fileStatus.Text = Localization.T("正在读取压缩包目录…");
                embeddedStatus.Text = Localization.T("正在准备只读预览…");
                embeddedStatus.ToolTip = null;
                passwordRow.Visibility = Visibility.Collapsed;
                passwordHint.Text = "";
                ClearFoundPasswordTag();
                ClearTree();
                // 首次列表返回前明确显示加载状态；真实条目到达时由 tree 消息替换。
                var loadingItem = new TreeViewItem { Header = TreeText(Localization.T("正在读取压缩包目录…")) };
                AutomationProperties.SetName(loadingItem, Localization.T("正在读取压缩包目录"));
                tree.Items.Add(loadingItem);
            }

            private static string Tr(string chinese, string english)
            {
                return Localization.IsEnglish ? english : chinese;
            }

            private FrameworkElement BuildNestedHeader(string header, string password)
            {
                var panel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
                panel.Children.Add(TreeText(header));
                var badge = CreateInlinePasswordTag(password);
                badge.Margin = new Thickness(8, 0, 0, 0);
                panel.Children.Add(badge);
                return panel;
            }

            private Button CreateInlinePasswordTag(string password)
            {
                var badge = new Button {
                    Style = (Style)Application.Current.FindResource("IconButton"),
                    Height = 22, MinHeight = 22, Padding = new Thickness(8, 0, 8, 0), FontSize = 12,
                    Content = Tr("密码：", "Password: ") + password,
                    ToolTip = Tr("点击复制密码", "Click to copy password")
                };
                AutomationProperties.SetName(badge, Tr("密码：", "Password: ") + password + Tr("，点击复制", ", click to copy"));
                badge.Click += (sender, args) => CopyInlinePassword(badge, password);
                inlinePasswordTags[badge] = password;
                if (foundPasswordScope != "outer" && password == foundPassword)
                    AutomationProperties.SetAutomationId(badge, "PreviewFoundPassword");
                return badge;
            }

            private void CopyInlinePassword(Button badge, string password)
            {
                bool ok = false;
                for (int i = 0; i < 5 && !ok; i++)
                {
                    try { Clipboard.SetText(password); ok = true; }
                    catch { System.Threading.Thread.Sleep(15); }
                }
                if (!ok)
                {
                    badge.Content = Tr("复制失败", "Copy failed");
                    AutomationProperties.SetName(badge, Tr("复制失败：", "Copy failed: ") + password);
                    return;
                }
                string prefix = Tr("已复制：", "Copied: ");
                badge.Content = prefix + password + "  ✓";
                AutomationProperties.SetName(badge, prefix + password + Tr("，点击可再次复制", ", click to copy again"));
                var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(1800) };
                timer.Tick += (sender, args) =>
                {
                    timer.Stop();
                    string current = badge.Content as string ?? "";
                    if (current.StartsWith(prefix, StringComparison.Ordinal))
                    {
                        badge.Content = Tr("密码：", "Password: ") + password;
                        AutomationProperties.SetName(badge, Tr("密码：", "Password: ") + password + Tr("，点击复制", ", click to copy"));
                    }
                };
                timer.Start();
            }

            private void UpdateInlinePasswordTagIds()
            {
                foreach (var pair in inlinePasswordTags)
                {
                    bool matched = foundPasswordScope != "outer" && pair.Value == foundPassword;
                    AutomationProperties.SetAutomationId(pair.Key, matched ? "PreviewFoundPassword" : "");
                }
            }

            private void ClearFoundPasswordTag()
            {
                foundPassword = foundPasswordSource = foundPasswordScope = "";
                passwordTagTimer.Stop();
                passwordTag.Content = "";
                passwordTag.ToolTip = null;
                passwordTag.Visibility = Visibility.Collapsed;
                AutomationProperties.SetAutomationId(passwordTag, "");
                AutomationProperties.SetName(passwordTag, "");
                UpdateInlinePasswordTagIds();
            }

            private void ShowFoundPassword(string password, string source, string scope)
            {
                if (string.IsNullOrEmpty(password))
                {
                    ClearFoundPasswordTag();
                    return;
                }
                foundPassword = password;
                foundPasswordSource = source ?? "";
                foundPasswordScope = scope ?? "";
                passwordTagTimer.Stop();
                if (foundPasswordScope == "outer")
                {
                    RenderFoundPassword(false);
                    AutomationProperties.SetAutomationId(passwordTag, "PreviewFoundPassword");
                    passwordTag.Visibility = Visibility.Visible;
                    PositionPasswordTag();
                    tree.Dispatcher.BeginInvoke(new Action(PositionPasswordTag), DispatcherPriority.Loaded);
                }
                else
                {
                    passwordTag.Content = "";
                    passwordTag.ToolTip = null;
                    passwordTag.Visibility = Visibility.Collapsed;
                    AutomationProperties.SetAutomationId(passwordTag, "");
                    AutomationProperties.SetName(passwordTag, "");
                }
                UpdateInlinePasswordTagIds();
            }

            private string FoundPasswordDetail()
            {
                string scopeText = foundPasswordScope == "outer" ? Tr("外层压缩包", "outer archive")
                    : foundPasswordScope == "embedded" ? Tr("内藏压缩包", "embedded archive")
                    : Tr("内层压缩包", "inner archive");
                string sourceText = foundPasswordSource == "library" ? Tr("来自密码库", "from password library")
                    : foundPasswordSource == "user" ? Tr("手动输入", "entered manually")
                    : Tr("已验证密码", "verified password");
                return scopeText + " · " + sourceText;
            }

            private void RenderFoundPassword(bool copied)
            {
                if (foundPassword.Length == 0)
                {
                    ClearFoundPasswordTag();
                    return;
                }
                string prefix = copied ? Tr("已复制：", "Copied: ") : Tr("密码：", "Password: ");
                string suffix = copied ? "  ✓" : "  ⧉";
                passwordTag.Content = prefix + foundPassword + suffix;
                passwordTag.ToolTip = copied ? Tr("已复制到剪贴板", "Copied to clipboard")
                    : Tr("点击复制密码", "Click to copy password") + " · " + FoundPasswordDetail();
                AutomationProperties.SetName(passwordTag,
                    copied ? prefix + foundPassword + Tr("，点击可再次复制", ", click to copy again")
                           : prefix + foundPassword + Tr("，点击复制", ", click to copy"));
                PositionPasswordTag();
                if (copied)
                {
                    passwordTagTimer.Stop();
                    passwordTagTimer.Start();
                }
            }

            private void CopyFoundPassword()
            {
                if (foundPassword.Length == 0)
                    return;
                bool ok = false;
                for (int i = 0; i < 5 && !ok; i++)
                {
                    try
                    {
                        Clipboard.SetText(foundPassword);
                        ok = true;
                    }
                    catch (Exception)
                    {
                        if (i < 4)
                            Thread.Sleep(40);
                    }
                }
                if (ok)
                    RenderFoundPassword(true);
                else
                {
                    passwordTag.ToolTip = Tr("复制到剪贴板失败，请重试", "Failed to copy to clipboard; try again");
                    AutomationProperties.SetName(passwordTag, Tr("复制失败：", "Copy failed: ") + foundPassword);
                }
                passwordTag.Focus();
            }

            private void PositionPasswordTag()
            {
                if (passwordTag.Visibility != Visibility.Visible || tree.Items.Count == 0)
                    return;
                var first = tree.Items[0] as TreeViewItem;
                if (first == null)
                    return;
                FrameworkElement row = null;
                try { row = first.Template != null ? first.Template.FindName("Row", first) as FrameworkElement : null; } catch { }
                if (row == null || row.ActualHeight <= 0)
                    return;
                try
                {
                    Point origin = row.TranslatePoint(new Point(0, 0), treeHost);
                    double top = origin.Y + Math.Max(0, (row.ActualHeight - passwordTag.ActualHeight) / 2);
                    double marginTop = Math.Max(0, Math.Round(top));
                    if (passwordTag.Margin.Top != marginTop)
                        passwordTag.Margin = new Thickness(0, marginTop, 24, 0);
                }
                catch { }
            }

            private void ClearTree()
            {
                inlinePasswordTags.Clear();
                tree.Items.Clear();
                nodes.Clear();
                checkedNodes.Clear();
                selectedNode = null;
                batchPending = false;
                UpdateFileButtons();
            }

            private void UpdateFileButtons()
            {
                bool leaf = selectedNode != null && !selectedNode.IsFolder && selectedNode.EntryPath.Length > 0;
                bool archive = leaf && selectedNode.IsArchive;
                extractFile.IsEnabled = openFile.IsEnabled = leaf && !loading && !fileActionPending;
                previewInner.IsEnabled = archive && !loading && !fileActionPending;
                UpdateBatchButtons();
            }

            // 「解压选中」以勾选条目为准；没有勾选时，当前选中的文件/压缩包（含内层/子项）
            // 也算选中，直接解压它；选中文件夹时解压其下已加载的文件。真正没有任何选中时才禁用。
            private List<PreviewNode> GetBatchNodes()
            {
                var current = new HashSet<PreviewNode>(nodes.Values.Select(item => item.Tag).OfType<PreviewNode>());
                var files = checkedNodes.Where(node => node.EntryPath.Length > 0 && current.Contains(node)).ToList();
                if (files.Count == 0 && selectedNode != null)
                {
                    if (!selectedNode.IsFolder)
                    {
                        if (selectedNode.EntryPath.Length > 0 && current.Contains(selectedNode))
                            files.Add(selectedNode);
                    }
                    else
                    {
                        var selectedItem = nodes.Values.FirstOrDefault(item => item.Tag == selectedNode);
                        if (selectedItem != null)
                            CollectLeafNodes(selectedItem, files, current);
                    }
                }
                return files;
            }

            private void CollectLeafNodes(TreeViewItem item, List<PreviewNode> files, HashSet<PreviewNode> current)
            {
                foreach (TreeViewItem child in item.Items)
                {
                    var node = child.Tag as PreviewNode;
                    if (node == null)
                        continue;
                    if (node.IsFolder)
                        CollectLeafNodes(child, files, current);
                    else if (node.EntryPath.Length > 0 && current.Contains(node))
                        files.Add(node);
                }
            }

            private void UpdateBatchButtons()
            {
                var batch = GetBatchNodes();
                int count = batch.Count;
                extractChecked.Content = count > 0 ? "解压选中 (" + count + ")" : "解压选中";
                // 只由「有没有选中条目」决定是否可用；读取目录/展开内层完成后会立刻恢复，
                // 不再因为 loading 或 fileActionPending 长时间保持禁用。
                extractChecked.IsEnabled = count > 0;
                bool anyCheckable = false;
                foreach (var item in nodes.Values)
                {
                    var node = item.Tag as PreviewNode;
                    if (node != null && node.EntryPath.Length > 0)
                    {
                        anyCheckable = true;
                        break;
                    }
                }
                selectAll.IsEnabled = anyCheckable;
                clearChecked.IsEnabled = checkedNodes.Count > 0;
            }

            private void ToggleNode(PreviewNode node, bool selected)
            {
                if (selected)
                    checkedNodes.Add(node);
                else
                    checkedNodes.Remove(node);
                UpdateBatchButtons();
            }

            private void SetAllVisibleChecks(bool selected)
            {
                foreach (var item in nodes.Values)
                {
                    var node = item.Tag as PreviewNode;
                    if (node == null || node.Check == null || item.Visibility != Visibility.Visible)
                        continue;
                    node.Check.IsChecked = selected;
                }
            }

            private void SetAllChecks(bool selected)
            {
                if (selected)
                {
                    SetAllVisibleChecks(true);
                    return;
                }
                foreach (var node in checkedNodes.ToList())
                    node.Check.IsChecked = false;
            }

            private void ExtractChecked()
            {
                if (batchPending)
                    return;
                var files = GetBatchNodes();
                if (files.Count == 0)
                    return;
                batchPending = true;
                fileActionPending = true;
                UpdateFileButtons();
                fileStatus.Text = "正在解压选中项…";
                var values = new List<string> { "extract-many", files.Count.ToString() };
                foreach (var node in files)
                {
                    values.Add(node.EntryPath);
                    values.Add(node.ArchivePath);
                }
                send(values.ToArray());
            }

            private void ApplyFilter()
            {
                string query = searchBox.Text.Trim();
                foreach (TreeViewItem item in tree.Items)
                    FilterItem(item, query, false);
            }

            private bool FilterItem(TreeViewItem item, string query, bool ancestorMatched)
            {
                var node = item.Tag as PreviewNode;
                bool matched = query.Length == 0 || ancestorMatched;
                if (!matched)
                {
                    string name = node != null ? node.DisplayName : (item.Header as string ?? "");
                    matched = name.IndexOf(query, StringComparison.CurrentCultureIgnoreCase) >= 0;
                }
                bool childMatched = false;
                foreach (TreeViewItem child in item.Items)
                    childMatched |= FilterItem(child, query, matched);
                bool visible = matched || childMatched;
                item.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
                if (visible && query.Length > 0 && item.Items.Count > 0)
                    item.IsExpanded = true;
                return visible;
            }

            private void SortItems(ItemCollection items)
            {
                var nodesInLevel = items.Cast<TreeViewItem>().Where(item => item.Tag is PreviewNode).ToList();
                if (nodesInLevel.Count < 2)
                    return;
                var others = items.Cast<TreeViewItem>().Where(item => !(item.Tag is PreviewNode)).ToList();
                nodesInLevel.Sort(CompareNodes);
                items.Clear();
                foreach (var item in nodesInLevel)
                    items.Add(item);
                foreach (var item in others)
                    items.Add(item);
            }

            private int CompareNodes(TreeViewItem left, TreeViewItem right)
            {
                var a = (PreviewNode)left.Tag;
                var b = (PreviewNode)right.Tag;
                if (a.IsFolder != b.IsFolder)
                    return a.IsFolder ? -1 : 1;
                return string.Compare(a.DisplayName, b.DisplayName, StringComparison.CurrentCultureIgnoreCase);
            }

            private void SelectNode(TreeViewItem item)
            {
                selectedNode = item == null ? null : item.Tag as PreviewNode;
                bool leaf = selectedNode != null && !selectedNode.IsFolder && selectedNode.EntryPath.Length > 0;
                bool archive = leaf && selectedNode.IsArchive;
                if (leaf)
                    fileStatus.Text = archive
                        ? Tr("已选择：", "Selected: ") + selectedNode.DisplayName + Tr("（可预览内层、用「解压选中」或「解压此文件」解压，也可直接打开）", " (preview inner archive, extract with \"Extract selected\" or \"Extract this file\", or open directly)")
                        : Tr("已选择：", "Selected: ") + selectedNode.DisplayName + Tr("（可用「解压选中」或「解压此文件」解压，也可直接打开）", " (extract with \"Extract selected\" or \"Extract this file\", or open directly)");
                else if (selectedNode != null && selectedNode.IsNested)
                {
                    fileStatus.Text = Tr("已选择嵌套压缩包：", "Selected nested archive: ") + selectedNode.DisplayName
                        + Tr("（可解压其中的文件，展开或勾选可指定范围）", " (expand or check items to extract)");
                    var nestedItem = nodes.Values.FirstOrDefault(entry => entry.Tag == selectedNode);
                    if (nestedItem != null && !nestedItem.IsExpanded)
                        nestedItem.IsExpanded = true;
                }
                else if (selectedNode != null && selectedNode.IsFolder)
                {
                    fileStatus.Text = Tr("已选择文件夹：", "Selected folder: ") + selectedNode.DisplayName + Tr("（可解压其中的文件，展开或勾选可指定范围）", " (expand or check items to extract)");
                    // 选中文件夹时按需展开，让「解压选中」能拿到下面的文件条目。
                    var folderItem = nodes.Values.FirstOrDefault(entry => entry.Tag == selectedNode);
                    if (folderItem != null && !folderItem.IsExpanded)
                        folderItem.IsExpanded = true;
                }
                else
                    fileStatus.Text = Tr("单击文件后可单独解压或直接打开", "Select a file to extract it alone or open it directly");
                UpdateFileButtons();
            }

            private void SendFile(string action, PreviewNode node)
            {
                if (node == null || node.IsFolder || node.EntryPath.Length == 0 || fileActionPending)
                    return;
                fileActionPending = true;
                UpdateFileButtons();
                fileStatus.Text = action == "open-file" ? Tr("正在打开…", "Opening…") : Tr("正在解压…", "Extracting…");
                send(new[] { action, node.EntryPath, node.DisplayName, node.ArchivePath });
            }

            private void SendExpand(PreviewNode node)
            {
                if (node == null || !node.IsArchive || fileActionPending)
                    return;
                fileActionPending = true;
                UpdateFileButtons();
                fileStatus.Text = Tr("正在读取内层压缩包…", "Reading inner archive…");
                send(new[] { "expand-node", node.Id });
            }

            private void Extract()
            {
                extract.IsEnabled = false;
                send(new[] { "extract" });
            }

            private static string FormatBytes(long bytes)
            {
                if (bytes >= 1073741824L)
                    return (bytes / 1073741824.0).ToString("0.0") + " GB";
                if (bytes >= 1048576L)
                    return (bytes / 1048576.0).ToString("0.0") + " MB";
                if (bytes >= 1024L)
                    return (bytes / 1024.0).ToString("0.0") + " KB";
                return bytes + (Localization.IsEnglish ? " B" : " 字节");
            }

            // 只显示探测自己报告的真实字节/处理量；没有总量时只写活动状态，不伪造百分比。
            private void ShowProbeProgress(string[] fields)
            {
                if (fields.Length < 6)
                    return;
                long done, total;
                long.TryParse(fields[2], out done);
                long.TryParse(fields[3], out total);
                string text;
                if (fields[5] == "bytes" && total > 0)
                {
                    long current = Math.Max(0, Math.Min(done, total));
                    int percent = (int)(current * 100 / total);
                    text = fields[1] + (Localization.IsEnglish ? ": " : "：") + FormatBytes(current) + " / " + FormatBytes(total)
                        + (Localization.IsEnglish ? " (" + percent + "%)" : "（" + percent + "%）");
                }
                else if (fields[5] == "activity")
                    text = fields[1] + (Localization.IsEnglish ? "… (in progress)" : "…（进行中）");
                else
                    return;
                embeddedStatus.Text = text;
                embeddedStatus.ToolTip = text;
            }

            internal void Receive(string[] fields)
            {
                switch (fields[0])
                {
                    case "state":
                        summary.Text = fields[1];
                        detail.Text = fields[2];
                        hint.Text = fields[3];
                        loadingSelection = true;
                        view.SelectedIndex = int.Parse(fields[4]) - 1;
                        loadingSelection = false;
                        archive.IsEnabled = true;
                        view.IsEnabled = fields[5] == "1";
                        unlock.Visibility = fields[6] == "1" ? Visibility.Visible : Visibility.Collapsed;
                        extract.IsEnabled = fields[7] == "1";
                        loading = false;
                        fileActionPending = false;
                        batchPending = false;
                        UpdateFileButtons();
                        break;
                    case "tree":
                        ClearTree();
                        destination.Text = fields[1];
                        fileStatus.Text = "单击文件后可单独解压或直接打开";
                        if (fields[2].Length != 0)
                        {
                            var placeholder = new TreeViewItem { Header = TreeText(fields[2]) };
                            AutomationProperties.SetName(placeholder, fields[2]);
                            tree.Items.Add(placeholder);
                        }
                        break;
                    case "items":
                        AppendNodes(fields);
                        break;
                    case "update":
                        AppendNodes(fields, true);
                        break;
                    case "embedded":
                        if (fields.Length > 2)
                        {
                            embeddedStatus.Text = fields[2];
                            embeddedStatus.ToolTip = fields[2];
                        }
                        break;
                    case "password":
                        if (fields.Length >= 5)
                        {
                            bool busy = fields[1] == "1";
                            bool canInput = fields[2] == "1";
                            passwordHint.Text = fields[4];
                            passwordHint.ToolTip = fields[4].Length > 0 ? fields[4] : null;
                            inputPassword.Visibility = canInput && !busy ? Visibility.Visible : Visibility.Collapsed;
                            cancelPassword.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
                            inputPassword.IsEnabled = !busy;
                            passwordRow.Visibility = (busy || canInput || fields[4].Length > 0)
                                ? Visibility.Visible : Visibility.Collapsed;
                        }
                        break;
                    case "found-password":
                        if (fields.Length >= 4)
                        {
                            if (fields[1].Length == 0)
                                ClearFoundPasswordTag();
                            else
                                ShowFoundPassword(fields[1], fields[2], fields[3]);
                        }
                        break;
                    case "progress":
                        ShowProbeProgress(fields);
                        break;
                    case "status":
                        if (loading)
                            summary.Text = fields[1];
                        fileActionPending = false;
                        batchPending = false;
                        fileStatus.Text = fields[1];
                        UpdateFileButtons();
                        break;
                    case "close":
                        Window.Close();
                        break;
                    case "error":
                        extract.IsEnabled = true;
                        fileActionPending = false;
                        batchPending = false;
                        fileStatus.Text = fields[1];
                        UpdateFileButtons();
                        SettingsMessageDialog.Info(Window, "SmartZip", Localization.T(fields[1]), true);
                        break;
                }
            }

            private static TextBlock TreeText(string value)
            {
                var text = new TextBlock { Text = value, VerticalAlignment = VerticalAlignment.Center };
                // 树节点默认沿用系统主题的黑色字，夜间主题下要显式换成主题浅色；白天保持系统默认，样式不变。
                if (SettingsTheme.EffectiveDark)
                    text.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
                return text;
            }

            private void AppendNodes(string[] fields, bool background = false)
            {
                TreeViewItem parent;
                var items = nodes.TryGetValue(fields[1], out parent) ? parent.Items : tree.Items;
                TreeViewItem previous;
                bool replacing = nodes.TryGetValue(fields[2], out previous);
                bool wasSelected = replacing && previous.IsSelected;
                int replaceIndex = replacing ? items.IndexOf(previous) : -1;
                if (background && !replacing)
                    return; // 后台更新必须替换已知节点，避免把占位子项当成整页清空。
                PreviewNode replacedNode = replacing ? previous.Tag as PreviewNode : null;
                bool replacedChecked = replacedNode != null && checkedNodes.Remove(replacedNode);
                bool selectionReplaced = replacedNode != null && selectedNode == replacedNode;
                if (replacing)
                {
                    items.Remove(previous);
                    nodes.Remove(fields[2]);
                }
                else if (parent != null)
                    items.Clear(); // Remove the placeholder used to expose the expand button.

                TreeViewItem first = null;
                PreviewNode transferredCheck = null;
                CheckBox transferredCheckBox = null;
                for (int i = 3; i + 7 < fields.Length; i += 8)
                {
                    string id = fields[i], type = fields[i + 1], header = fields[i + 2], entryPath = fields[i + 3], archivePath = fields[i + 4];
                    long size;
                    long.TryParse(fields[i + 5], out size);
                    bool isNested = type == "nested";
                    var node = new PreviewNode {
                        Id = id,
                        EntryPath = entryPath,
                        DisplayName = type == "folder" ? header.TrimEnd('\\') : header,
                        ArchivePath = archivePath,
                        IsFolder = type == "folder" || isNested,
                        IsNested = isNested,
                        IsArchive = type == "archive",
                        Size = size,
                        Time = fields[i + 6],
                        Password = fields[i + 7] ?? ""
                    };
                    FrameworkElement headerContent;
                    if ((type == "leaf" || type == "archive") && entryPath.Length > 0)
                    {
                        CheckBox check = new CheckBox {
                            VerticalAlignment = VerticalAlignment.Center,
                            Margin = new Thickness(0, 0, 6, 0),
                            Focusable = true
                        };
                        // 圆形样式来自 SettingsStyles.xaml 的隐式 CheckBox 样式；这里只补无障碍名称。
                        AutomationProperties.SetName(check, "选择 " + header);
                        check.Checked += (sender, args) => ToggleNode(node, true);
                        check.Unchecked += (sender, args) => ToggleNode(node, false);
                        if (replacedChecked && replacedNode != null
                            && entryPath == replacedNode.EntryPath && archivePath == replacedNode.ArchivePath)
                        {
                            transferredCheck = node;
                            transferredCheckBox = check;
                        }
                        var label = TreeText(header);
                        node.Check = check;
                        var panel = new StackPanel { Orientation = Orientation.Horizontal };
                        panel.Children.Add(check);
                        panel.Children.Add(label);
                        headerContent = panel;
                    }
                    else
                    {
                        headerContent = type == "nested" && node.Password.Length > 0
                            ? BuildNestedHeader(header, node.Password) : TreeText(header);
                    }
                    var item = new TreeViewItem { Header = headerContent, Tag = node };
                    KeyboardNavigation.SetTabNavigation(item, KeyboardNavigationMode.Continue);
                    AutomationProperties.SetName(item, header);
                    nodes.Add(id, item);
                    if (background && replaceIndex >= 0)
                        items.Insert(Math.Min(replaceIndex, items.Count), item);
                    else
                        items.Add(item);
                    if (first == null)
                        first = item;
                    if (type == "folder" || type == "nested")
                    {
                        item.Items.Add(new TreeViewItem());
                        item.Expanded += (sender, args) =>
                        {
                            if (args.OriginalSource == item && item.Items.Count == 1 && ((TreeViewItem)item.Items[0]).Header == null)
                                send(new[] { "expand", id });
                        };
                        if (type == "nested")
                        {
                            item.IsExpanded = true;
                            send(new[] { "expand", id });
                        }
                    }
                    if ((type == "leaf" || type == "archive") && entryPath.Length > 0)
                    {
                        item.ToolTip = node.IsArchive ? "双击预览内层" : "双击直接打开";
                        item.MouseDoubleClick += (sender, args) =>
                        {
                            if (item.IsSelected && !fileActionPending)
                            {
                                args.Handled = true;
                                if (node.IsArchive)
                                    SendExpand(node);
                                else
                                    SendFile("open-file", node);
                            }
                        };
                        var menu = new ContextMenu();
                        if (node.IsArchive)
                        {
                            var innerItem = new MenuItem { Header = "预览内层" };
                            innerItem.Click += (sender, args) => SendExpand(node);
                            menu.Items.Add(innerItem);
                        }
                        var extractItem = new MenuItem { Header = "解压此文件" };
                        extractItem.Click += (sender, args) => SendFile("extract-file", node);
                        var openItem = new MenuItem { Header = "直接打开" };
                        openItem.Click += (sender, args) => SendFile("open-file", node);
                        menu.Items.Add(extractItem);
                        menu.Items.Add(openItem);
                        item.ContextMenu = menu;
                    }
                    if (type == "more")
                    {
                        item.MouseDoubleClick += (sender, args) => { if (item.IsSelected) send(new[] { "more", id }); };
                        item.KeyDown += (sender, args) =>
                        {
                            if (args.Key == Key.Enter && item.IsSelected)
                            {
                                send(new[] { "more", id });
                                args.Handled = true;
                            }
                        };
                    }
                }
                UpdateInlinePasswordTagIds();
                if (transferredCheck != null)
                {
                    checkedNodes.Add(transferredCheck);
                    if (transferredCheckBox != null)
                        transferredCheckBox.IsChecked = true;
                }
                if (background)
                {
                    // 原地替换，不滚动、不抢焦点；原本选中的节点尽量保持选中，并同步可解压状态。
                    if (wasSelected && first != null)
                    {
                        first.IsSelected = true;
                        SelectNode(first);
                    }
                    else if (selectionReplaced)
                        SelectNode(null);
                }
                else if (replacing && first != null)
                {
                    first.IsSelected = true;
                    first.BringIntoView();
                    if (wasSelected || selectionReplaced)
                        SelectNode(first);
                }
                else if (parent == null && tree.Items.Count == 1 && first != null && first.HasItems)
                    first.IsExpanded = true;
                if (!background)
                    SortItems(items);
                ApplyFilter();
                UpdateBatchButtons();
                tree.Dispatcher.BeginInvoke(new Action(PositionPasswordTag), DispatcherPriority.Loaded);
            }
        }
    }
}
