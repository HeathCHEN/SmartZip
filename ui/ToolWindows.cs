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

namespace SmartZip.Settings
{
    internal static partial class Program
    {
        [DllImport("kernel32.dll")]
        private static extern bool IsValidCodePage(uint codePage);

        private static void RunToolWindow(Application app, NamedPipeClientStream pipe, string mode)
        {
            var encoding = new UnicodeEncoding(false, false);
            using (var reader = new StreamReader(pipe, encoding, false, 4096, true))
            using (var writer = new StreamWriter(pipe, encoding, 4096, true) { AutoFlush = true, NewLine = "\n" })
            {
                var initial = ReadFields(reader);
                if (initial == null)
                    return;
                if (mode == "preview")
                {
                    var preview = new PreviewWindow(initial.Skip(1), values =>
                    {
                        try { writer.WriteLine(Encode(values)); }
                        catch (IOException) { }
                    });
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

        private static Window ToolWindow(string title, double width)
        {
            return new Window {
                Title = title, Width = width, WindowStartupLocation = WindowStartupLocation.CenterScreen,
                FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI"),
                FontSize = 14, UseLayoutRounding = true, Background = ToolBrush("Canvas"), Foreground = ToolBrush("Ink")
            };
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

        private static void PrepareToolDialog(Window window, StackPanel body, Control first, Button confirm)
        {
            window.ResizeMode = ResizeMode.NoResize;
            window.SizeToContent = SizeToContent.Height;
            window.ShowInTaskbar = false;
            confirm.IsDefault = true;
            var actions = ToolActions(new Button { Content = "取消", IsCancel = true }, confirm);
            actions.Margin = new Thickness(0, 14, 0, 0);
            body.Children.Add(actions);
            window.Content = body;
            window.Loaded += (sender, args) => Keyboard.Focus(first);
        }

        private static string ShowPasswordPrompt(string title, string description, Window owner, Action<Window> onReady = null)
        {
            var window = ToolWindow(title, 440);
            if (owner != null)
            {
                window.Owner = owner;
                window.WindowStartupLocation = WindowStartupLocation.CenterOwner;
            }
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
            PrepareToolDialog(window, body, input, confirm);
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
            const string title = "请选择或输入你需要的代码页";
            var presets = new[] {
                new CodePageChoice { Name = "简体中文（GBK）", Code = "936" },
                new CodePageChoice { Name = "繁体中文（大五码）", Code = "950" },
                new CodePageChoice { Name = "日文（Shift_JIS）", Code = "932" },
                new CodePageChoice { Name = "韩文（EUC-KR）", Code = "949" },
                new CodePageChoice { Name = "UTF-8 Unicode", Code = "65001" }
            };
            var custom = saved.ToList();
            var window = ToolWindow(title, 435);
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
            PrepareToolDialog(window, body, choices, confirm);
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
            internal bool IsArchive;
        }

        private sealed class PreviewWindow
        {
            internal readonly Window Window;
            private readonly Action<string[]> send;
            private readonly ComboBox archive = new ComboBox();
            private readonly ComboBox view = new ComboBox();
            private readonly TextBox destination = new TextBox { IsReadOnly = true, IsTabStop = false };
            private readonly TreeView tree = new TreeView();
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
            private bool loadingSelection;
            private bool loading;
            private bool fileActionPending;
            private PreviewNode selectedNode;

            internal PreviewWindow(IEnumerable<string> archives, Action<string[]> send)
            {
                this.send = send;
                Window = ToolWindow("SmartZip - 解压前预览", 680);
                Window.Height = 625;
                Window.MinWidth = 555;
                Window.MinHeight = 465;
                var layout = new DockPanel { Margin = new Thickness(18) };
                var header = new StackPanel();
                var title = ToolText("解压前预览", 24);
                title.FontWeight = FontWeights.SemiBold;
                header.Children.Add(title);
                archive.ItemsSource = archives.ToArray();
                archive.SelectedIndex = 0;
                archive.Margin = new Thickness(0, 8, 0, 8);
                AutomationProperties.SetName(archive, "压缩包");
                header.Children.Add(archive);
                header.Children.Add(summary);
                detail.Margin = new Thickness(0, 4, 0, 10);
                detail.Foreground = ToolBrush("Muted");
                header.Children.Add(detail);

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
                var actions = ToolActions(extract, ToolButton("关闭", Window.Close));
                var fileActions = ToolActions(extractFile, previewInner, openFile);
                var fileBar = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
                fileStatus.Foreground = ToolBrush("Muted");
                fileStatus.VerticalAlignment = VerticalAlignment.Center;
                fileStatus.Text = "单击文件后可单独解压或直接打开";
                DockPanel.SetDock(fileActions, Dock.Right);
                fileBar.Children.Add(fileActions);
                fileBar.Children.Add(fileStatus);
                DockPanel.SetDock(fileBar, Dock.Top);
                var footer = new DockPanel { Margin = new Thickness(0, 8, 0, 0) };
                hint.Foreground = ToolBrush("Muted");
                hint.Margin = new Thickness(0, 0, 0, 8);
                DockPanel.SetDock(hint, Dock.Top);
                footer.Children.Add(hint);
                DockPanel.SetDock(unlock, Dock.Left);
                footer.Children.Add(unlock);
                footer.Children.Add(actions);
                DockPanel.SetDock(footer, Dock.Bottom);
                layout.Children.Add(footer);
                layout.Children.Add(fileBar);

                tree.Background = ToolBrush("Surface");
                tree.BorderBrush = ToolBrush("Line");
                AutomationProperties.SetName(tree, "压缩包目录");
                layout.Children.Add(tree);
                Window.Content = layout;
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
                summary.Text = "正在读取压缩包目录…";
                detail.Text = hint.Text = destination.Text = "";
                fileStatus.Text = "正在读取压缩包目录…";
                ClearTree();
            }

            private void ClearTree()
            {
                tree.Items.Clear();
                nodes.Clear();
                selectedNode = null;
                UpdateFileButtons();
            }

            private void UpdateFileButtons()
            {
                bool leaf = selectedNode != null && !selectedNode.IsFolder && selectedNode.EntryPath.Length > 0;
                bool archive = leaf && selectedNode.IsArchive;
                extractFile.IsEnabled = openFile.IsEnabled = leaf && !loading && !fileActionPending;
                previewInner.IsEnabled = archive && !loading && !fileActionPending;
            }

            private void SelectNode(TreeViewItem item)
            {
                selectedNode = item == null ? null : item.Tag as PreviewNode;
                bool leaf = selectedNode != null && !selectedNode.IsFolder && selectedNode.EntryPath.Length > 0;
                bool archive = leaf && selectedNode.IsArchive;
                fileStatus.Text = leaf
                    ? "已选择：" + selectedNode.DisplayName + (archive ? "（可预览内层、解压或直接打开）" : "（可单独解压或直接打开）")
                    : "单击文件后可单独解压或直接打开";
                UpdateFileButtons();
            }

            private void SendFile(string action, PreviewNode node)
            {
                if (node == null || node.IsFolder || node.EntryPath.Length == 0 || fileActionPending)
                    return;
                fileActionPending = true;
                UpdateFileButtons();
                fileStatus.Text = action == "open-file" ? "正在打开…" : "正在解压…";
                send(new[] { action, node.EntryPath, node.DisplayName, node.ArchivePath });
            }

            private void SendExpand(PreviewNode node)
            {
                if (node == null || !node.IsArchive || fileActionPending)
                    return;
                fileActionPending = true;
                UpdateFileButtons();
                fileStatus.Text = "正在读取内层压缩包…";
                send(new[] { "expand-node", node.Id });
            }

            private void Extract()
            {
                extract.IsEnabled = false;
                send(new[] { "extract" });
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
                        UpdateFileButtons();
                        break;
                    case "tree":
                        ClearTree();
                        destination.Text = fields[1];
                        fileStatus.Text = "单击文件后可单独解压或直接打开";
                        if (fields[2].Length != 0)
                            tree.Items.Add(new TreeViewItem { Header = fields[2] });
                        break;
                    case "items":
                        AppendNodes(fields);
                        break;
                    case "status":
                        if (loading)
                            summary.Text = fields[1];
                        fileActionPending = false;
                        fileStatus.Text = fields[1];
                        UpdateFileButtons();
                        break;
                    case "close":
                        Window.Close();
                        break;
                    case "error":
                        extract.IsEnabled = true;
                        fileActionPending = false;
                        fileStatus.Text = fields[1];
                        UpdateFileButtons();
                        MessageBox.Show(Window, fields[1], "SmartZip", MessageBoxButton.OK, MessageBoxImage.Error);
                        break;
                }
            }

            private void AppendNodes(string[] fields)
            {
                TreeViewItem parent;
                var items = nodes.TryGetValue(fields[1], out parent) ? parent.Items : tree.Items;
                TreeViewItem previous;
                bool replacing = nodes.TryGetValue(fields[2], out previous);
                if (replacing)
                {
                    items.Remove(previous);
                    nodes.Remove(fields[2]);
                }
                else if (parent != null)
                    items.Clear(); // Remove the placeholder used to expose the expand button.

                TreeViewItem first = null;
                for (int i = 3; i + 4 < fields.Length; i += 5)
                {
                    string id = fields[i], type = fields[i + 1], header = fields[i + 2], entryPath = fields[i + 3], archivePath = fields[i + 4];
                    var node = new PreviewNode {
                        Id = id,
                        EntryPath = entryPath,
                        DisplayName = type == "folder" ? "" : header,
                        ArchivePath = archivePath,
                        IsFolder = type == "folder",
                        IsArchive = type == "archive"
                    };
                    var item = new TreeViewItem { Header = header, Tag = node };
                    nodes.Add(id, item);
                    items.Add(item);
                    if (first == null)
                        first = item;
                    if (type == "folder")
                    {
                        item.Items.Add(new TreeViewItem());
                        item.Expanded += (sender, args) =>
                        {
                            if (args.OriginalSource == item && item.Items.Count == 1 && ((TreeViewItem)item.Items[0]).Header == null)
                                send(new[] { "expand", id });
                        };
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
                if (replacing && first != null)
                {
                    first.IsSelected = true;
                    first.BringIntoView();
                }
                else if (parent == null && tree.Items.Count == 1 && first != null && first.HasItems)
                    first.IsExpanded = true;
            }
        }
    }
}
