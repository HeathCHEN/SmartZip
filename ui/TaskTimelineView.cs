using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace SmartZip.Settings
{
    // 一条阶段记录，由 SmartZip.ahk 的 timeline 管道消息（7 个字段一组）解析而来。
    internal sealed class TaskStage
    {
        internal int Id;
        internal int Parent;
        internal string Name;
        internal long StartMs;
        internal long DurMs;
        internal string Status;
        internal string Kind;
    }

    // 任务明细的“分步骤耗时瀑布图”：左侧可折叠树，右侧共享时间轴。
    // 条形位置 = 相对任务开始时间，长度 = 真实持续时间；没有计时数据的旧日志只显示文字并标“未测量”。
    internal sealed class TaskTimelineView : Grid
    {
        private const int RowHeight = 26;
        private const int DisplayLimit = 400;
        private const double LabelColumnMinWidth = 132;
        // 缩进上限：在左侧列最小宽度下仍给展开按钮和「最耗时」徽标留出完整空间。
        private const double MaxLabelIndent = 48;

        private readonly Grid rows = new Grid();
        private readonly ScrollViewer scroll = new ScrollViewer();
        private readonly TextBlock hint = new TextBlock();
        private readonly TextBlock axisStart = new TextBlock();
        private readonly TextBlock axisMid = new TextBlock();
        private readonly TextBlock axisEnd = new TextBlock();
        private readonly Dictionary<int, List<FrameworkElement>> parts = new Dictionary<int, List<FrameworkElement>>();
        private readonly Dictionary<int, RowDefinition> rowHeights = new Dictionary<int, RowDefinition>();
        private readonly Dictionary<int, List<int>> children = new Dictionary<int, List<int>>();
        private readonly Dictionary<int, int> parents = new Dictionary<int, int>();
        private readonly Dictionary<int, TaskStage> stages = new Dictionary<int, TaskStage>();
        private readonly Dictionary<int, int> depths = new Dictionary<int, int>();
        private readonly Dictionary<int, Button> expanders = new Dictionary<int, Button>();
        private readonly HashSet<int> collapsed = new HashSet<int>();
        private readonly List<int> order = new List<int>();

        private long totalMs;
        private bool measured;
        private int longestId;

        internal event Action<TaskStage> StageActivated;

        internal TaskTimelineView()
        {
            ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.9, GridUnitType.Star), MinWidth = LabelColumnMinWidth });
            ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2.1, GridUnitType.Star) });
            ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto, MinWidth = 116 });
            RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

            var header = new Grid { Margin = new Thickness(10, 2, 8, 4) };
            var legend = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
            AddLegend(legend, "成功", "StageOk");
            AddLegend(legend, "最耗时", "StageLongest");
            AddLegend(legend, "失败", "Validation");
            AddLegend(legend, "排队", "StageGroup");
            AddLegend(legend, "等待输入", "StageWait");
            AddLegend(legend, "进行中", "IconAccent");
            AddLegend(legend, "未测量", "StageUnknown");
            header.Children.Add(legend);
            Grid.SetRow(header, 0);
            Grid.SetColumnSpan(header, 3);
            Children.Add(header);

            var axisRow = new Grid { Margin = new Thickness(0, 0, 0, 2) };
            axisRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.9, GridUnitType.Star), MinWidth = LabelColumnMinWidth });
            axisRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2.1, GridUnitType.Star) });
            axisRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto, MinWidth = 116 });
            var stepLabel = new TextBlock { Text = "步骤", FontSize = 11, Margin = new Thickness(10, 0, 0, 0) };
            stepLabel.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            axisRow.Children.Add(stepLabel);
            var axis = new Grid { Margin = new Thickness(0, 0, 6, 0) };
            axis.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            axis.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            axis.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            axis.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            axis.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            axisStart.FontSize = 11;
            axisMid.FontSize = 11;
            axisEnd.FontSize = 11;
            AutomationProperties.SetName(axisStart, "时间轴起点");
            AutomationProperties.SetHelpText(axisStart, "0 毫秒");
            axisMid.HorizontalAlignment = HorizontalAlignment.Center;
            axisEnd.HorizontalAlignment = HorizontalAlignment.Right;
            axisStart.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            axisMid.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            axisEnd.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            axis.Children.Add(axisStart);
            Grid.SetColumn(axisMid, 2);
            axis.Children.Add(axisMid);
            Grid.SetColumn(axisEnd, 4);
            axis.Children.Add(axisEnd);
            Grid.SetColumn(axis, 1);
            axisRow.Children.Add(axis);
            Grid.SetRow(axisRow, 1);
            Grid.SetColumnSpan(axisRow, 3);
            Children.Add(axisRow);

            rows.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.9, GridUnitType.Star), MinWidth = LabelColumnMinWidth });
            rows.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2.1, GridUnitType.Star) });
            rows.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto, MinWidth = 116 });
            scroll.Content = rows;
            scroll.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            scroll.HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled;
            scroll.Padding = new Thickness(0);
            Grid.SetRow(scroll, 2);
            Grid.SetColumnSpan(scroll, 3);
            Children.Add(scroll);

            hint.FontSize = 13;
            hint.HorizontalAlignment = HorizontalAlignment.Center;
            hint.VerticalAlignment = VerticalAlignment.Center;
            hint.IsHitTestVisible = false;
            hint.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            Grid.SetRow(hint, 2);
            Grid.SetColumnSpan(hint, 3);
            Children.Add(hint);

            Clear();
        }

        private static void AddLegend(WrapPanel panel, string label, string brushKey)
        {
            var dot = new Border {
                Width = 9, Height = 9, CornerRadius = new CornerRadius(2),
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 4, 0)
            };
            dot.SetResourceReference(Border.BackgroundProperty, brushKey);
            panel.Children.Add(dot);
            var text = new TextBlock { Text = label, FontSize = 11, VerticalAlignment = VerticalAlignment.Center };
            text.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            panel.Children.Add(text);
        }

        internal void Clear()
        {
            rows.Children.Clear();
            rows.RowDefinitions.Clear();
            parts.Clear();
            rowHeights.Clear();
            children.Clear();
            parents.Clear();
            stages.Clear();
            depths.Clear();
            expanders.Clear();
            collapsed.Clear();
            order.Clear();
            totalMs = 0;
            measured = false;
            longestId = 0;
            hint.Text = "正在读取任务步骤…";
            hint.Visibility = Visibility.Visible;
            scroll.Visibility = Visibility.Collapsed;
            axisStart.Text = axisMid.Text = axisEnd.Text = "";
        }

        internal void Show(IList<TaskStage> list, long total, bool totalMeasured, string emptyHint = null)
        {
            Clear();
            totalMs = Math.Max(0, total);
            measured = totalMeasured && totalMs > 0;
            if (list == null || list.Count == 0)
            {
                hint.Text = emptyHint ?? "这条任务没有可显示的步骤。";
                return;
            }

            foreach (var stage in list)
            {
                if (stage == null || stage.Id <= 0 || stages.ContainsKey(stage.Id))
                    continue;
                stages[stage.Id] = stage;
                parents[stage.Id] = stage.Parent;
                if (!children.ContainsKey(stage.Parent))
                    children[stage.Parent] = new List<int>();
                children[stage.Parent].Add(stage.Id);
                order.Add(stage.Id);
            }
            if (stages.Count == 0)
            {
                hint.Text = "这条任务没有可显示的步骤。";
                return;
            }

            // 最耗时优先指向有实测的具体子步骤：先找叶子普通步骤，再退到叶子分组/其他
            // 实测步骤（例如没有子步骤的“实际解压”）；父分组、排队、交接和未测量一律不选。
            long longest = -1;
            List<int> kids;
            foreach (var id in order)
            {
                TaskStage stage = stages[id];
                if (stage.Kind != "normal" || stage.Status == "unknown" || stage.DurMs <= 0)
                    continue;
                if (children.TryGetValue(id, out kids) && kids.Count > 0)
                    continue;
                if (stage.DurMs > longest)
                {
                    longest = stage.DurMs;
                    longestId = id;
                }
            }
            if (longestId == 0)
                foreach (var id in order)
                {
                    TaskStage stage = stages[id];
                    if (!IsConcreteTimedStage(stage))
                        continue;
                    if (children.TryGetValue(id, out kids) && kids.Count > 0)
                        continue;
                    if (stage.DurMs > longest)
                    {
                        longest = stage.DurMs;
                        longestId = id;
                    }
                }

            var ordered = new List<int>();
            var seen = new HashSet<int>();
            Action<int> visit = null;
            visit = id =>
            {
                if (!seen.Add(id))
                    return;
                ordered.Add(id);
                List<int> childIds;
                if (children.TryGetValue(id, out childIds))
                    foreach (int child in childIds)
                        visit(child);
            };
            foreach (var id in order)
            {
                int parent = parents[id];
                if (parent <= 0 || !stages.ContainsKey(parent))
                    visit(id);
            }
            foreach (var id in order)
                if (!seen.Contains(id))
                    ordered.Add(id);

            int shown = Math.Min(ordered.Count, DisplayLimit);
            for (int i = 0; i < shown; i++)
                AddRow(ordered[i]);

            if (measured)
            {
                axisStart.Text = "0";
                axisMid.Text = FormatDuration(totalMs / 2);
                axisEnd.Text = FormatDuration(totalMs);
            }
            else
            {
                axisStart.Text = "";
                axisMid.Text = "未记录计时起点与总耗时";
                axisEnd.Text = "";
            }
            hint.Text = ordered.Count > shown
                ? "另有 " + (ordered.Count - shown).ToString(CultureInfo.InvariantCulture) + " 项未显示，可切到「文字详情」查看"
                : "";
            hint.Visibility = ordered.Count > shown ? Visibility.Visible : Visibility.Collapsed;
            hint.VerticalAlignment = VerticalAlignment.Bottom;
            scroll.Visibility = Visibility.Visible;
            ApplyVisibility();
        }

        private void AddRow(int id)
        {
            TaskStage stage = stages[id];
            int depth = DepthOf(id);
            bool isLongest = id == longestId;
            bool hasTiming = measured && stage.Status != "unknown";

            var row = new RowDefinition { Height = new GridLength(RowHeight) };
            rows.RowDefinitions.Add(row);
            rowHeights[id] = row;

            // 步骤名占据可收缩的星号列，展开按钮和「最耗时」徽标是自动列：
            // 名字太长时只省略步骤名，徽标始终完整显示。
            double indent = Math.Min(depth * 14.0, MaxLabelIndent);
            var tree = new Grid { VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(6 + indent, 0, 6, 0) };
            tree.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            tree.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            tree.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            List<int> kids;
            if (children.TryGetValue(id, out kids) && kids.Count > 0)
            {
                var expander = new Button {
                    Content = "▾", Width = 18, Height = 18, Padding = new Thickness(0),
                    FontSize = 10, Focusable = false, VerticalAlignment = VerticalAlignment.Center,
                    Margin = new Thickness(0, 0, 3, 0), Cursor = Cursors.Hand, ToolTip = "折叠或展开子步骤"
                };
                expander.Style = (Style)Application.Current.FindResource("QuickButton");
                AutomationProperties.SetName(expander, "折叠或展开 " + stage.Name);
                expander.Click += (sender, args) => Toggle(id);
                expanders[id] = expander;
                tree.Children.Add(expander);
            }
            else
            {
                tree.Children.Add(new Border { Width = 21 });
            }

            var name = new TextBlock {
                Text = stage.Name, FontSize = 13, VerticalAlignment = VerticalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis, ToolTip = stage.Name
            };
            name.SetResourceReference(TextBlock.ForegroundProperty, stage.Status == "unknown" ? "Muted" : "Ink");
            if (isLongest)
                name.FontWeight = FontWeights.SemiBold;
            Grid.SetColumn(name, 1);
            tree.Children.Add(name);
            Border badge = null;
            if (isLongest)
            {
                badge = new Border { CornerRadius = new CornerRadius(3), Padding = new Thickness(5, 1, 5, 1),
                    Margin = new Thickness(6, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
                badge.SetResourceReference(Border.BackgroundProperty, "StageLongest");
                badge.Child = new TextBlock { Text = "最耗时", FontSize = 10, Foreground = Brushes.White };
                Grid.SetColumn(badge, 2);
                tree.Children.Add(badge);
                AutomationProperties.SetName(badge, "最耗时");
            }
            string measure = stage.Status == "unknown" ? "未测量" : FormatDuration(stage.DurMs);
            string automationName = stage.Status == "unknown"
                ? stage.Name + "，未测量"
                : stage.Name + "，" + StatusText(stage) + "，" + measure;
            if (isLongest)
                automationName += "，最耗时";
            AutomationProperties.SetName(name, automationName);
            AutomationProperties.SetHelpText(name, stage.Status == "unknown"
                ? "旧日志没有计时字段"
                : "开始 +" + stage.StartMs.ToString(CultureInfo.InvariantCulture) + " 毫秒，持续 " +
                  stage.DurMs.ToString(CultureInfo.InvariantCulture) + " 毫秒");
            Grid.SetColumn(tree, 0);
            Grid.SetRow(tree, rows.RowDefinitions.Count - 1);
            rows.Children.Add(tree);

            var timeline = new Grid { Height = 22, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) };
            var guide = new Border { CornerRadius = new CornerRadius(4) };
            guide.SetResourceReference(Border.BackgroundProperty, "StageTrack");
            guide.Opacity = 0.55;
            timeline.Children.Add(guide);
            if (hasTiming)
            {
                long start = Math.Max(0, Math.Min(stage.StartMs, totalMs));
                long duration = Math.Max(0, Math.Min(stage.DurMs, totalMs - start));
                long rest = Math.Max(0, totalMs - start - duration);
                timeline.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Weight(start), GridUnitType.Star) });
                timeline.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Weight(duration), GridUnitType.Star) });
                timeline.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Weight(rest), GridUnitType.Star) });
                var bar = new Border { CornerRadius = new CornerRadius(3), Margin = new Thickness(0, 3, 0, 3), MinWidth = 2 };
                bar.SetResourceReference(Border.BackgroundProperty, BarBrush(stage, isLongest));
                Grid.SetColumn(bar, 1);
                timeline.Children.Add(bar);
            }
            Grid.SetColumn(timeline, 1);
            Grid.SetRow(timeline, rows.RowDefinitions.Count - 1);
            rows.Children.Add(timeline);

            var meta = new TextBlock {
                FontSize = 12, VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(8, 0, 6, 0), HorizontalAlignment = HorizontalAlignment.Right,
                Text = stage.Status == "unknown" ? "未测量" : FormatDuration(stage.DurMs) + " · " + StatusText(stage),
                ToolTip = stage.Status == "unknown"
                    ? "旧日志没有耗时字段，只显示已有信息"
                    : "开始 +" + stage.StartMs.ToString(CultureInfo.InvariantCulture) + " 毫秒，持续 " +
                      stage.DurMs.ToString(CultureInfo.InvariantCulture) + " 毫秒"
            };
            meta.SetResourceReference(TextBlock.ForegroundProperty, MetaBrush(stage, isLongest));
            Grid.SetColumn(meta, 2);
            Grid.SetRow(meta, rows.RowDefinitions.Count - 1);
            rows.Children.Add(meta);

            Action<object, MouseButtonEventArgs> activate = (sender, args) =>
            {
                if (StageActivated != null)
                    StageActivated(stage);
                args.Handled = true;
            };
            tree.MouseLeftButtonUp += (sender, args) => activate(sender, args);
            timeline.MouseLeftButtonUp += (sender, args) => activate(sender, args);
            meta.MouseLeftButtonUp += (sender, args) => activate(sender, args);

            parts[id] = new List<FrameworkElement> { tree, timeline, meta };
        }

        private static double Weight(long value)
        {
            return Math.Max(0.0001, value);
        }

        private int DepthOf(int id)
        {
            int depth;
            if (depths.TryGetValue(id, out depth))
                return depth;
            int parent = parents.ContainsKey(id) ? parents[id] : 0;
            depth = parent > 0 && stages.ContainsKey(parent) ? DepthOf(parent) + 1 : 0;
            if (depth > 20)
                depth = 20;
            depths[id] = depth;
            return depth;
        }

        private void Toggle(int id)
        {
            if (collapsed.Contains(id))
                collapsed.Remove(id);
            else
                collapsed.Add(id);
            Button expander;
            if (expanders.TryGetValue(id, out expander))
                expander.Content = collapsed.Contains(id) ? "▸" : "▾";
            ApplyVisibility();
        }

        private void ApplyVisibility()
        {
            foreach (var id in order)
            {
                bool hide = false;
                int parent = parents.ContainsKey(id) ? parents[id] : 0;
                int guard = 0;
                while (parent > 0 && stages.ContainsKey(parent) && guard++ < 50)
                {
                    if (collapsed.Contains(parent))
                    {
                        hide = true;
                        break;
                    }
                    parent = parents.ContainsKey(parent) ? parents[parent] : 0;
                }
                List<FrameworkElement> cells;
                if (!parts.TryGetValue(id, out cells))
                    continue;
                foreach (var cell in cells)
                    cell.Visibility = hide ? Visibility.Collapsed : Visibility.Visible;
                RowDefinition row;
                if (rowHeights.TryGetValue(id, out row))
                    row.Height = new GridLength(hide ? 0 : RowHeight);
            }
        }

        private static bool IsConcreteTimedStage(TaskStage stage)
        {
            // 排队/交接只是辅助说明，未测量没有真实耗时；都不参与“最耗时”。
            return stage.Status != "unknown" && stage.DurMs > 0
                && stage.Kind != "wait" && stage.Kind != "queue" && stage.Kind != "meta";
        }

        private static string BarBrush(TaskStage stage, bool longest)
        {
            if (longest)
                return "StageLongest";
            switch (stage.Status)
            {
                case "fail": return "Validation";
                case "cancel": return "StageCancel";
                case "run": return stage.Kind == "wait" ? "StageWait" : "IconAccent";
                case "ok":
                    if (stage.Kind == "wait")
                        return "StageWait";
                    if (stage.Kind == "queue")
                        return "StageGroup";
                    return stage.Kind == "group" ? "StageGroup" : "StageOk";
                default: return "StageUnknown";
            }
        }

        private static string MetaBrush(TaskStage stage, bool longest)
        {
            if (longest)
                return "StageLongest";
            switch (stage.Status)
            {
                case "fail": return "Validation";
                case "cancel": return "StageCancel";
                case "run": return stage.Kind == "wait" ? "StageWait" : "IconAccent";
                case "ok": return stage.Kind == "wait" ? "StageWait" : "Muted";
                default: return "Muted";
            }
        }

        internal static string StatusText(TaskStage stage)
        {
            if (stage.Kind == "queue")
                return "排队";
            switch (stage.Status)
            {
                case "ok": return "成功";
                case "fail": return "失败";
                case "cancel": return "已取消";
                case "run": return stage.Kind == "wait" ? "等待输入" : "进行中";
                default: return "未测量";
            }
        }

        internal static string FormatDuration(long ms)
        {
            if (ms < 0)
                ms = 0;
            if (ms < 1000)
                return ms.ToString(CultureInfo.InvariantCulture) + " 毫秒";
            double seconds = ms / 1000.0;
            if (seconds < 60)
                return seconds.ToString("0.00", CultureInfo.InvariantCulture) + " 秒";
            long minutes = (long)Math.Floor(seconds / 60);
            return minutes.ToString(CultureInfo.InvariantCulture) + " 分 " +
                (seconds - minutes * 60).ToString("0.0", CultureInfo.InvariantCulture) + " 秒";
        }
    }
}
