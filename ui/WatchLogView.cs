using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Media;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    /// <summary>
    /// Embedded watch-history view shown at the bottom of the download-watch settings page.
    /// Reuses the task list's LogTable/DataGrid column styles and detail-pane interaction,
    /// reading the structured watch-records.txt (with legacy watch.log fallback) directly
    /// from the data dir, and refreshes automatically while visible.
    /// </summary>
    internal sealed class WatchLogView : UserControl
    {
        private readonly string dataDir;
        private readonly DataGrid table = new DataGrid();
        private readonly TextBox search = new TextBox { MinWidth = 200 };
        private readonly TextBlock countText = new TextBlock();
        private readonly TextBlock noticeText = new TextBlock();
        private readonly TextBlock emptyText = new TextBlock();
        private Border detailCard;
        private readonly TextBox detailText = new TextBox();
        private Button copyPath;
        private Button openLocation;
        private Button openOutput;
        private readonly List<WatchLogEntry> entries = new List<WatchLogEntry>();
        private readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(1500) };
        private string[] searchTerms = new string[0];
        private string selectedKey;
        private string lastStamp = "";
        private bool refreshing;
        private bool applying;
        private readonly Action restartWatch;
        private readonly Action retryWatch;
        private readonly Action pruneWatch;
        private FrameworkElement headerPresenter;
        private const double HeaderCornerRadius = 6;

        internal WatchLogView(string dataDir = null, Action restartWatch = null, Action retryWatch = null, Action pruneWatch = null)
        {
            this.dataDir = string.IsNullOrEmpty(dataDir) ? DefaultDataDir() : dataDir;
            this.restartWatch = restartWatch;
            this.retryWatch = retryWatch;
            this.pruneWatch = pruneWatch;
            Content = BuildContent();
            Loaded += (sender, args) =>
            {
                Refresh(true);
                timer.Start();
                AttachHeaderClip();
            };
            Unloaded += (sender, args) => timer.Stop();
            timer.Tick += (sender, args) => Refresh(false);
        }

        private static string DefaultDataDir()
        {
            // Match the watcher's WatchDataDir(): honor LOCALAPPDATA first so isolated test
            // workspaces and redirected profiles read the same file the watcher writes.
            string dir = Environment.GetEnvironmentVariable("LOCALAPPDATA");
            if (string.IsNullOrEmpty(dir))
                dir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return System.IO.Path.Combine(dir, "SmartZip");
        }

        private FrameworkElement BuildContent()
        {
            var root = new Grid();
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            var toolbar = new WrapPanel { Margin = new Thickness(0, 0, 0, 4) };
            var searchRow = new StackPanel {
                Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(0, 0, 10, 6)
            };
            var searchLabel = new TextBlock { Text = "搜索", VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) };
            searchLabel.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
            searchRow.Children.Add(searchLabel);
            search.ToolTip = "按文件名、路径、来源目录、结果或原因搜索。多个关键词以空格分隔。";
            AutomationProperties.SetName(search, "搜索监视记录");
            search.TextChanged += (sender, args) =>
            {
                searchTerms = search.Text.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
                ApplyFilter();
            };
            searchRow.Children.Add(search);
            toolbar.Children.Add(searchRow);
            toolbar.Children.Add(ToolButton("清空记录", ClearRecords, "清空监视记录历史；已处理文件状态保留，不会重复解压。"));
            toolbar.Children.Add(ToolButton("打开数据目录", OpenDataDirectory, "打开保存监视记录和原始日志的文件夹"));
            if (restartWatch != null)
                toolbar.Children.Add(ToolButton("重启监视", () => restartWatch(), "重启后台下载监视进程，让设置立即生效"));
            if (retryWatch != null)
                toolbar.Children.Add(ToolButton("重试未完成项", () => retryWatch(), "清空失败、跳过或已提示的记录，下次扫描会重新检查这些文件"));
            if (pruneWatch != null)
                toolbar.Children.Add(ToolButton("清理失效标记", () => pruneWatch(), "移除源压缩包或产物已不存在的处理标记（含旧版跳过状态）；仍存在的产物不会重复解压"));
            countText.Margin = new Thickness(10, 0, 0, 0);
            countText.VerticalAlignment = VerticalAlignment.Center;
            countText.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            toolbar.Children.Add(countText);
            noticeText.Margin = new Thickness(10, 0, 0, 0);
            noticeText.VerticalAlignment = VerticalAlignment.Center;
            noticeText.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            toolbar.Children.Add(noticeText);
            Grid.SetRow(toolbar, 0);
            root.Children.Add(toolbar);

            table.AutoGenerateColumns = false;
            table.IsReadOnly = true;
            table.SelectionMode = DataGridSelectionMode.Single;
            table.SelectionUnit = DataGridSelectionUnit.FullRow;
            table.HeadersVisibility = DataGridHeadersVisibility.Column;
            table.CanUserAddRows = false;
            table.CanUserResizeRows = false;
            table.Style = (Style)Application.Current.FindResource("LogTable");
            table.Columns.Add(new DataGridTextColumn {
                Header = "时间", Binding = new Binding("Time"), Width = DataGridLength.Auto,
                ElementStyle = (Style)Application.Current.FindResource("LogTimeText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "文件名", Binding = new Binding("Name"), Width = new DataGridLength(1.1, DataGridLengthUnitType.Star), MinWidth = 130,
                ElementStyle = (Style)Application.Current.FindResource("LogFileText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "来源目录", Binding = new Binding("SourceDir"), Width = new DataGridLength(1.3, DataGridLengthUnitType.Star), MinWidth = 140,
                ElementStyle = (Style)Application.Current.FindResource("LogTrimmedText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "方式", Binding = new Binding("Mode"), Width = DataGridLength.Auto,
                ElementStyle = (Style)Application.Current.FindResource("LogTrimmedText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "结果", Binding = new Binding("Result"), Width = DataGridLength.Auto,
                ElementStyle = (Style)Application.Current.FindResource("WatchResultText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "原因", Binding = new Binding("Reason"), Width = new DataGridLength(1.8, DataGridLengthUnitType.Star), MinWidth = 150,
                ElementStyle = (Style)Application.Current.FindResource("LogTrimmedText")
            });
            AutomationProperties.SetName(table, "监视记录");
            table.SelectionChanged += (sender, args) => { if (!applying) UpdateDetail(); };
            emptyText.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            emptyText.FontSize = 13;
            emptyText.Text = "暂无监视记录";
            emptyText.HorizontalAlignment = HorizontalAlignment.Center;
            emptyText.VerticalAlignment = VerticalAlignment.Center;
            emptyText.IsHitTestVisible = false;
            var tableContent = new Grid { Height = 212 };
            tableContent.Children.Add(table);
            tableContent.Children.Add(emptyText);
            var tableCard = Card(tableContent, "Surface");
            tableCard.Padding = new Thickness(7);
            Grid.SetRow(tableCard, 1);
            root.Children.Add(tableCard);

            var detailPanel = new Grid();
            detailPanel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            detailPanel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var detailHeader = new DockPanel { Margin = new Thickness(2, 0, 2, 4) };
            var actions = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
            copyPath = SmallButton("复制路径", CopySelectedPath, "复制这条记录的完整文件路径");
            openLocation = SmallButton("打开所在目录", OpenSelectedLocation, "在资源管理器中打开文件所在目录");
            openOutput = SmallButton("打开产物", OpenSelectedOutput, "打开解压产物或其所在目录");
            foreach (var button in new[] { copyPath, openLocation, openOutput })
                actions.Children.Add(button);
            DockPanel.SetDock(actions, Dock.Right);
            detailHeader.Children.Add(actions);
            var detailTitle = new TextBlock { Text = "记录详情", FontSize = 13, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
            detailTitle.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
            detailHeader.Children.Add(detailTitle);
            detailPanel.Children.Add(detailHeader);
            detailText.IsReadOnly = true;
            detailText.BorderThickness = new Thickness(0);
            detailText.Background = Brushes.Transparent;
            detailText.Padding = new Thickness(0);
            detailText.TextWrapping = TextWrapping.Wrap;
            detailText.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            detailText.Height = 104;
            detailText.SetResourceReference(Control.ForegroundProperty, "Ink");
            AutomationProperties.SetName(detailText, "记录详情");
            detailText.Text = "选择一条记录查看详情。";
            Grid.SetRow(detailText, 1);
            detailPanel.Children.Add(detailText);
            detailCard = Card(detailPanel, "Surface");
            detailCard.Padding = new Thickness(8, 6, 8, 8);
            detailCard.Margin = new Thickness(0, 10, 0, 0);
            detailCard.Visibility = Visibility.Collapsed;
            Grid.SetRow(detailCard, 2);
            root.Children.Add(detailCard);
            return root;
        }

        private static Border Card(UIElement child, string background)
        {
            var card = new Border { BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Child = child };
            card.SetResourceReference(Border.BackgroundProperty, background);
            card.SetResourceReference(Border.BorderBrushProperty, "Line");
            return card;
        }

        // 监视记录表头只裁掉左上/右上两个直角，让表头底色跟随卡片圆角风格；底部保持直角以衔接表体，
        // 列宽、横向滚动、列头交互和既有表头模板都不变。裁掉的是表头底色，露出的正是卡片自身背景。
        private void AttachHeaderClip()
        {
            if (headerPresenter == null)
            {
                table.ApplyTemplate();
                headerPresenter = table.Template.FindName("PART_ColumnHeadersPresenter", table) as FrameworkElement;
                if (headerPresenter == null)
                    headerPresenter = FindVisualChild<DataGridColumnHeadersPresenter>(table);
                if (headerPresenter == null)
                    return;
                headerPresenter.SizeChanged += (sender, args) => UpdateHeaderClip();
            }
            UpdateHeaderClip();
        }

        private void UpdateHeaderClip()
        {
            if (headerPresenter == null)
                return;
            double width = headerPresenter.ActualWidth;
            double height = headerPresenter.ActualHeight;
            if (width <= 0 || height <= 0)
            {
                headerPresenter.Clip = null;
                return;
            }
            double radius = Math.Min(HeaderCornerRadius, Math.Min(width, height) / 2);
            var geometry = new StreamGeometry();
            using (StreamGeometryContext context = geometry.Open())
            {
                context.BeginFigure(new Point(radius, 0), true, true);
                context.LineTo(new Point(width - radius, 0), true, false);
                context.ArcTo(new Point(width, radius), new Size(radius, radius), 0, false, SweepDirection.Clockwise, true, false);
                context.LineTo(new Point(width, height), true, false);
                context.LineTo(new Point(0, height), true, false);
                context.LineTo(new Point(0, radius), true, false);
                context.ArcTo(new Point(radius, 0), new Size(radius, radius), 0, false, SweepDirection.Clockwise, true, false);
            }
            geometry.Freeze();
            headerPresenter.Clip = geometry;
        }

        private static T FindVisualChild<T>(DependencyObject parent) where T : DependencyObject
        {
            if (parent == null)
                return null;
            int count = VisualTreeHelper.GetChildrenCount(parent);
            for (int i = 0; i < count; i++)
            {
                DependencyObject child = VisualTreeHelper.GetChild(parent, i);
                var match = child as T;
                if (match != null)
                    return match;
                match = FindVisualChild<T>(child);
                if (match != null)
                    return match;
            }
            return null;
        }

        private static Button ToolButton(string label, Action click, string tip)
        {
            var button = new Button { Content = label, ToolTip = tip, Margin = new Thickness(0, 0, 6, 6) };
            button.Click += (sender, args) => click();
            return button;
        }

        private static Button SmallButton(string label, Action click, string tip)
        {
            var button = new Button {
                Content = label, ToolTip = tip, MinHeight = 28, FontSize = 13,
                Padding = new Thickness(9, 3, 9, 3), Margin = new Thickness(4, 0, 0, 0)
            };
            button.Click += (sender, args) => click();
            return button;
        }

        private void Refresh(bool force)
        {
            if (refreshing)
                return;
            string stamp = WatchLogStore.Stamp(dataDir);
            if (!force && stamp == lastStamp)
                return;
            lastStamp = stamp;
            refreshing = true;
            try
            {
                var loaded = WatchLogStore.Load(dataDir);
                loaded.Reverse();
                entries.Clear();
                entries.AddRange(loaded);
            }
            catch
            {
            }
            finally
            {
                refreshing = false;
            }
            ApplyFilter();
        }

        private void ApplyFilter()
        {
            applying = true;
            try
            {
                var selected = table.SelectedItem as WatchLogRow;
                if (selected != null)
                    selectedKey = selected.Key;
                var rows = new List<WatchLogRow>();
                foreach (var entry in entries)
                {
                    if (!Matches(entry))
                        continue;
                    rows.Add(new WatchLogRow(entry));
                }
                table.ItemsSource = rows;
                if (selectedKey != null)
                {
                    var match = rows.FirstOrDefault(row => row.Key == selectedKey);
                    if (match != null)
                    {
                        table.SelectedItem = match;
                        table.ScrollIntoView(match);
                    }
                    else
                        selectedKey = null;
                }
                countText.Text = searchTerms.Length == 0
                    ? "共 " + entries.Count.ToString(CultureInfo.InvariantCulture) + " 条记录"
                    : "共 " + entries.Count.ToString(CultureInfo.InvariantCulture) + " 条记录（筛选出 " +
                        rows.Count.ToString(CultureInfo.InvariantCulture) + " 条）";
                emptyText.Text = searchTerms.Length > 0 ? "没有匹配的监视记录" : "暂无监视记录";
                emptyText.Visibility = rows.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            }
            finally
            {
                applying = false;
            }
            UpdateDetail();
        }

        private bool Matches(WatchLogEntry entry)
        {
            if (searchTerms.Length == 0)
                return true;
            string text = entry.Time + " " + entry.Name + " " + entry.Path + " " + entry.SourceDir + " " +
                entry.Mode + " " + entry.Result + " " + entry.Reason + " " + entry.Output;
            foreach (string term in searchTerms)
                if (text.IndexOf(term, StringComparison.OrdinalIgnoreCase) < 0)
                    return false;
            return true;
        }

        private void UpdateDetail()
        {
            var row = table.SelectedItem as WatchLogRow;
            bool hasRow = row != null;
            detailCard.Visibility = hasRow ? Visibility.Visible : Visibility.Collapsed;
            copyPath.IsEnabled = openLocation.IsEnabled = hasRow;
            openOutput.IsEnabled = hasRow && !string.IsNullOrEmpty(row.Output) &&
                (File.Exists(row.Output) || Directory.Exists(row.Output));
            if (!hasRow)
            {
                detailText.Text = "选择一条记录查看详情。";
                return;
            }
            var text = new StringBuilder();
            text.AppendLine("时间：" + row.Time);
            text.AppendLine("文件：" + row.File);
            text.AppendLine("来源目录：" + row.SourceDir);
            text.AppendLine("方式：" + (string.IsNullOrEmpty(row.Mode) ? "—" : row.Mode));
            text.AppendLine("结果：" + row.Result);
            text.AppendLine("原因：" + (string.IsNullOrEmpty(row.Reason) ? "—" : row.Reason));
            text.Append("产物：" + (string.IsNullOrEmpty(row.Output) ? "—" : row.Output));
            detailText.Text = text.ToString();
        }

        private void ClearRecords()
        {
            try
            {
                WatchLogStore.Clear(dataDir);
                lastStamp = "";
                selectedKey = null;
                entries.Clear();
                ApplyFilter();
                noticeText.Text = "已清空监视记录";
            }
            catch (Exception error)
            {
                noticeText.Text = "清空失败：" + error.Message;
            }
        }

        private void CopySelectedPath()
        {
            var row = table.SelectedItem as WatchLogRow;
            if (row == null)
                return;
            try
            {
                Clipboard.SetText(row.File);
                noticeText.Text = "已复制路径";
            }
            catch (Exception error)
            {
                noticeText.Text = "复制失败：" + error.Message;
            }
        }

        private void OpenSelectedLocation()
        {
            var row = table.SelectedItem as WatchLogRow;
            if (row == null)
                return;
            try
            {
                if (!string.IsNullOrEmpty(row.File) && File.Exists(row.File))
                {
                    Process.Start(new ProcessStartInfo("explorer.exe", "/select,\"" + row.File + "\"") { UseShellExecute = true });
                    return;
                }
                if (!string.IsNullOrEmpty(row.File) && Directory.Exists(row.File))
                {
                    Process.Start(new ProcessStartInfo("explorer.exe", "\"" + row.File + "\"") { UseShellExecute = true });
                    return;
                }
                if (!string.IsNullOrEmpty(row.SourceDir) && Directory.Exists(row.SourceDir))
                {
                    Process.Start(new ProcessStartInfo("explorer.exe", "\"" + row.SourceDir + "\"") { UseShellExecute = true });
                    return;
                }
                string parent = "";
                try { parent = System.IO.Path.GetDirectoryName(row.File) ?? ""; } catch { }
                if (parent.Length > 0 && Directory.Exists(parent))
                {
                    Process.Start(new ProcessStartInfo("explorer.exe", "\"" + parent + "\"") { UseShellExecute = true });
                    return;
                }
                noticeText.Text = "找不到文件所在目录";
            }
            catch (Exception error)
            {
                noticeText.Text = "打开目录失败：" + error.Message;
            }
        }

        private void OpenSelectedOutput()
        {
            var row = table.SelectedItem as WatchLogRow;
            if (row == null || string.IsNullOrEmpty(row.Output))
                return;
            try
            {
                if (!File.Exists(row.Output) && !Directory.Exists(row.Output))
                {
                    noticeText.Text = "产物已不存在";
                    return;
                }
                Process.Start(new ProcessStartInfo(row.Output) { UseShellExecute = true });
            }
            catch (Exception error)
            {
                noticeText.Text = "打开产物失败：" + error.Message;
            }
        }

        private void OpenDataDirectory()
        {
            try
            {
                if (!Directory.Exists(dataDir))
                    Directory.CreateDirectory(dataDir);
                Process.Start(new ProcessStartInfo("explorer.exe", "\"" + dataDir + "\"") { UseShellExecute = true });
            }
            catch (Exception error)
            {
                noticeText.Text = "打开目录失败：" + error.Message;
            }
        }

        private sealed class WatchLogRow
        {
            internal string Key;
            public string Time { get; set; }
            public string Name { get; set; }
            public string File { get; set; }
            public string SourceDir { get; set; }
            public string Mode { get; set; }
            public string Result { get; set; }
            public string Reason { get; set; }
            public string Output { get; set; }

            internal WatchLogRow(WatchLogEntry entry)
            {
                Key = entry.Key;
                Time = entry.Time;
                Name = entry.Name;
                File = entry.Path;
                SourceDir = entry.SourceDir;
                Mode = entry.Mode;
                Result = entry.Result;
                Reason = entry.Reason;
                Output = entry.Output;
            }
        }
    }
}
