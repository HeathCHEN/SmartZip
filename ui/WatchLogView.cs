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
        // Records table / detail pane default heights used while the view is not laid out yet.
        // Once loaded they scale with the page viewport so tall windows use the extra room
        // instead of keeping the two panes at a fixed, cramped size.
        private const double MinTableHeight = 290;
        private const double MaxTableHeight = 720;
        private const double MinDetailHeight = 128;
        private const double MaxDetailHeight = 330;

        private readonly string dataDir;
        private readonly DataGrid table = new DataGrid();
        private readonly TextBox search = new TextBox { MinWidth = 200 };
        private readonly TextBlock countText = new TextBlock();
        private readonly TextBlock noticeText = new TextBlock();
        private readonly TextBlock emptyText = new TextBlock();
        private Grid tableContent;
        private Border detailCard;
        private readonly TextBox detailText = new TextBox();
        private ScrollViewer pageScroll;
        private bool wheelHandoffAttached;
        private bool adaptiveQueued;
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
        private readonly Func<bool> showChain;

        internal WatchLogView(string dataDir = null, Action restartWatch = null, Action retryWatch = null, Action pruneWatch = null, Func<bool> showChain = null)
        {
            this.dataDir = string.IsNullOrEmpty(dataDir) ? DefaultDataDir() : dataDir;
            this.restartWatch = restartWatch;
            this.retryWatch = retryWatch;
            this.pruneWatch = pruneWatch;
            this.showChain = showChain;
            Content = BuildContent();
            DataGridHeaderRounding.Attach(table);
            Loaded += (sender, args) =>
            {
                HookAdaptiveSizing();
                Refresh(true);
                timer.Start();
            };
            Unloaded += (sender, args) =>
            {
                UnhookAdaptiveSizing();
                timer.Stop();
            };
            timer.Tick += (sender, args) => Refresh(false);
        }

        private void HookAdaptiveSizing()
        {
            if (pageScroll != null)
                return;
            DependencyObject current = this;
            while (current != null)
            {
                current = VisualTreeHelper.GetParent(current);
                pageScroll = current as ScrollViewer;
                if (pageScroll != null)
                    break;
            }
            if (pageScroll == null)
                return;
            if (!wheelHandoffAttached)
            {
                wheelHandoffAttached = true;
                SettingsWheelHandoff.Attach(table, pageScroll);
                SettingsWheelHandoff.Attach(detailText, pageScroll);
            }
            pageScroll.SizeChanged += OnPageScrollSizeChanged;
            QueueAdaptiveHeights();
        }

        private void UnhookAdaptiveSizing()
        {
            if (pageScroll == null)
                return;
            pageScroll.SizeChanged -= OnPageScrollSizeChanged;
            pageScroll = null;
        }

        private void OnPageScrollSizeChanged(object sender, SizeChangedEventArgs args)
        {
            QueueAdaptiveHeights();
        }

        private void QueueAdaptiveHeights()
        {
            if (adaptiveQueued)
                return;
            adaptiveQueued = true;
            Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(() =>
            {
                adaptiveQueued = false;
                UpdateAdaptiveHeights();
            }));
        }

        private void UpdateAdaptiveHeights()
        {
            if (pageScroll == null || tableContent == null || detailText == null)
                return;
            double viewport = pageScroll.ViewportHeight;
            if (double.IsNaN(viewport) || viewport <= 0)
                viewport = pageScroll.ActualHeight;
            if (double.IsNaN(viewport) || viewport <= 0)
                return;
            // Size the table and detail pane from the visible page height so tall windows use
            // the extra room instead of keeping both panes at a fixed, cramped size. The small
            // reservation (84) covers the table/detail card borders and padding, the record
            // section bottom margin and a little breathing room, so when the page is scrolled
            // to the records the table header stays fully visible above the detail pane.
            double combined = Clamp(viewport - 84, MinTableHeight + MinDetailHeight, MaxTableHeight + MaxDetailHeight);
            double detailHeight = Math.Round(Clamp(combined * 0.32, MinDetailHeight, MaxDetailHeight));
            double tableHeight = Math.Round(Clamp(combined - detailHeight, MinTableHeight, MaxTableHeight));
            if (Math.Abs(tableContent.Height - tableHeight) > 0.5)
                tableContent.Height = tableHeight;
            if (Math.Abs(detailText.Height - detailHeight) > 0.5)
                detailText.Height = detailHeight;
        }

        private static double Clamp(double value, double minimum, double maximum)
        {
            return value < minimum ? minimum : (value > maximum ? maximum : value);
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
                Header = "时间", Binding = new Binding("Time"), Width = DataGridLength.Auto, MinWidth = 148,
                ElementStyle = (Style)Application.Current.FindResource("LogTimeText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "文件名", Binding = new Binding("Name"), Width = new DataGridLength(1.1, DataGridLengthUnitType.Star), MinWidth = 110,
                ElementStyle = (Style)Application.Current.FindResource("LogFileText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "来源目录", Binding = new Binding("SourceDir"), Width = new DataGridLength(1.3, DataGridLengthUnitType.Star), MinWidth = 120,
                ElementStyle = (Style)Application.Current.FindResource("LogTrimmedText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "方式", Binding = new Binding("Mode"), Width = DataGridLength.Auto, MinWidth = 128,
                ElementStyle = (Style)Application.Current.FindResource("LogTrimmedText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "结果", Binding = new Binding("Result"), Width = DataGridLength.Auto, MinWidth = 86,
                ElementStyle = (Style)Application.Current.FindResource("WatchResultText")
            });
            table.Columns.Add(new DataGridTextColumn {
                Header = "原因", Binding = new Binding("Reason"), Width = new DataGridLength(1.8, DataGridLengthUnitType.Star), MinWidth = 120,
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
            tableContent = new Grid { Height = MinTableHeight };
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
            detailText.Height = MinDetailHeight;
            detailText.SetResourceReference(Control.ForegroundProperty, "Ink");
            AutomationProperties.SetName(detailText, "记录详情");
            detailText.Text = "选择一条记录查看详情。";
            Grid.SetRow(detailText, 1);
            detailPanel.Children.Add(detailText);
            detailCard = Card(detailPanel, "Surface");
            detailCard.Padding = new Thickness(8, 6, 8, 8);
            detailCard.Margin = new Thickness(0, 10, 0, 0);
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

        internal void RefreshLocalization()
        {
            UpdateDetail();
        }

        internal void RefreshChainVisibility()
        {
            ApplyFilter();
        }

        private bool ChainVisible()
        {
            return showChain == null || showChain();
        }

        private bool Matches(WatchLogEntry entry)
        {
            if (searchTerms.Length == 0)
                return true;
            string text = entry.Time + " " + entry.Name + " " + entry.Path + " " + entry.SourceDir + " " +
                entry.Mode + " " + entry.Result + " " + entry.Reason + " " + entry.Output + " " +
                Localization.T(entry.Mode) + " " + Localization.T(entry.Result) + " " + Localization.T(entry.Reason);
            if (ChainVisible())
                text += " " + entry.Chain;
            foreach (string term in searchTerms)
                if (text.IndexOf(term, StringComparison.OrdinalIgnoreCase) < 0)
                    return false;
            return true;
        }

        private void UpdateDetail()
        {
            var row = table.SelectedItem as WatchLogRow;
            bool hasRow = row != null;
            copyPath.IsEnabled = openLocation.IsEnabled = hasRow;
            openOutput.IsEnabled = hasRow && !string.IsNullOrEmpty(row.Output) &&
                (File.Exists(row.Output) || Directory.Exists(row.Output));
            if (!hasRow)
            {
                detailText.Text = Localization.T("选择一条记录查看详情。");
                return;
            }
            var text = new StringBuilder();
            text.AppendLine(Localization.T("时间：") + row.Time);
            text.AppendLine(Localization.T("文件：") + row.File);
            text.AppendLine(Localization.T("来源目录：") + row.SourceDir);
            text.AppendLine(Localization.T("方式：") + (string.IsNullOrEmpty(row.Mode) ? "—" : Localization.T(row.Mode)));
            text.AppendLine(Localization.T("结果：") + Localization.T(row.Result));
            text.AppendLine(Localization.T("原因：") + (string.IsNullOrEmpty(row.Reason) ? "—" : Localization.T(row.Reason)));
            text.Append(Localization.T("产物：") + (string.IsNullOrEmpty(row.Output) ? "—" : row.Output));
            if (ChainVisible() && !string.IsNullOrEmpty(row.Chain))
                text.AppendLine().Append(Localization.T("链路：") + row.Chain);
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
            public string Chain { get; set; }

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
                Chain = entry.Chain;
            }
        }
    }
}
