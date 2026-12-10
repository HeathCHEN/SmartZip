using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    // 界面自测钩子：设置 SMARTZIP_UI_PROBE_FILE 后，把当前视觉树里文字/控件实际生效的
    // 前景色、最近几层背景色和按钮底边状态写到该文件。测试脚本删除文件即可请求下一次
    // 快照，因此可以逐步操作界面（切主题、悬停、展开）再读取，不影响正常运行时。
    internal static class SettingsUiProbe
    {
        private static readonly string Path = Environment.GetEnvironmentVariable("SMARTZIP_UI_PROBE_FILE");
        private static DispatcherTimer timer;

        internal static void Start(Window window)
        {
            if (string.IsNullOrEmpty(Path))
                return;
            timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(120) };
            timer.Tick += (sender, args) => Capture(window);
            timer.Start();
            window.Closed += (sender, args) =>
            {
                if (timer != null)
                    timer.Stop();
                timer = null;
            };
        }

        private static void Capture(Window window)
        {
            if (window == null || !window.IsLoaded || File.Exists(Path))
                return;
            try
            {
                var lines = new List<string>();
                Walk(window, lines);
                string temp = Path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                File.WriteAllLines(temp, lines, new UTF8Encoding(false));
                if (File.Exists(Path))
                    File.Delete(Path);
                File.Move(temp, Path);
            }
            catch (Exception)
            {
                // 探针只用于自测，任何异常都不能影响设置窗口。
            }
        }

        private static void Walk(DependencyObject node, List<string> lines)
        {
            var element = node as FrameworkElement;
            if (element != null)
            {
                string line = Describe(element);
                if (line != null)
                    lines.Add(line);
            }
            int count = VisualTreeHelper.GetChildrenCount(node);
            for (int i = 0; i < count; i++)
                Walk(VisualTreeHelper.GetChild(node, i), lines);
        }

        private static string Describe(FrameworkElement element)
        {
            var text = element as TextBlock;
            var control = element as Control;
            string name = AutomationProperties.GetName(element);
            string content = text != null ? text.Text : null;
            bool named = !string.IsNullOrEmpty(name);
            bool bottom = element.Name == "BottomEdge";
            if (!named && string.IsNullOrEmpty(content) && !bottom)
                return null;

            object foreground = null;
            if (text != null)
                foreground = text.Foreground;
            else if (control != null)
                foreground = control.Foreground;

            var backgrounds = new List<string>();
            for (DependencyObject parent = element; parent != null && backgrounds.Count < 3;
                parent = VisualTreeHelper.GetParent(parent))
            {
                Brush brush = null;
                var panel = parent as Panel;
                var frame = parent as Border;
                var host = parent as Control;
                var surface = parent as Window;
                if (frame != null)
                    brush = frame.Background;
                else if (panel != null)
                    brush = panel.Background;
                else if (host != null)
                    brush = host.Background;
                else if (surface != null)
                    brush = surface.Background;
                if (brush != null)
                    backgrounds.Add(FormatBrush(brush));
            }

            string extra = "";
            if (element is Button || element is ToggleButton || element is CheckBox)
            {
                var button = element as Control;
                extra = "borderbrush=" + FormatBrush(button.BorderBrush)
                    + ";borderthickness=" + button.BorderThickness
                    + ";bottom=" + BottomState(element);
            }
            else if (bottom)
            {
                extra = "bottom-of=" + OwnerName(element);
            }

            return string.Join("\t", new[]
            {
                element.GetType().Name,
                Escape(name),
                Escape(content),
                FormatBrush(foreground),
                backgrounds.Count > 0 ? backgrounds[0] : "-",
                backgrounds.Count > 1 ? backgrounds[1] : "-",
                backgrounds.Count > 2 ? backgrounds[2] : "-",
                element.IsEnabled ? "1" : "0",
                element.Visibility.ToString(),
                Geometry(element),
                Escape(extra)
            });
        }

        // 屏幕像素坐标，和 PrintWindow 截图对齐，自测脚本据此裁剪每个控件来取实际像素色。
        private static string Geometry(FrameworkElement element)
        {
            try
            {
                Point origin = element.PointToScreen(new Point(0, 0));
                Point corner = element.PointToScreen(new Point(element.ActualWidth, element.ActualHeight));
                return string.Format(CultureInfo.InvariantCulture, "{0},{1},{2},{3}",
                    (int)Math.Round(origin.X), (int)Math.Round(origin.Y),
                    (int)Math.Round(corner.X - origin.X), (int)Math.Round(corner.Y - origin.Y));
            }
            catch (InvalidOperationException)
            {
                return ",,,";
            }
        }

        private static string BottomState(FrameworkElement button)
        {
            var edge = FindEdge(button);
            if (edge == null)
                return "none";
            return edge.Visibility + "/" + FormatBrush(edge.BorderBrush);
        }

        private static Border FindEdge(DependencyObject root)
        {
            int count = VisualTreeHelper.GetChildrenCount(root);
            for (int i = 0; i < count; i++)
            {
                var child = VisualTreeHelper.GetChild(root, i);
                var border = child as Border;
                if (border != null && border.Name == "BottomEdge")
                    return border;
                var nested = FindEdge(child);
                if (nested != null)
                    return nested;
            }
            return null;
        }

        private static string OwnerName(DependencyObject element)
        {
            for (DependencyObject parent = VisualTreeHelper.GetParent(element); parent != null;
                parent = VisualTreeHelper.GetParent(parent))
            {
                var framework = parent as FrameworkElement;
                if (framework == null)
                    continue;
                string name = AutomationProperties.GetName(framework);
                if (!string.IsNullOrEmpty(name))
                    return name;
            }
            return "";
        }

        private static string FormatBrush(object brush)
        {
            var solid = brush as SolidColorBrush;
            if (solid == null)
                return brush == null ? "-" : brush.ToString();
            Color color = solid.Color;
            return string.Format(CultureInfo.InvariantCulture, "#{0:X2}{1:X2}{2:X2}{3:X2}",
                color.A, color.R, color.G, color.B);
        }

        private static string Escape(string value)
        {
            return value == null ? "" : value.Replace("\t", " ").Replace("\r", " ").Replace("\n", " ");
        }
    }
}
