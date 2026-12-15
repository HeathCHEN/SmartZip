using System;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private static readonly AppearanceMode[] AppearanceModes = new[]
        {
            AppearanceMode.Light, AppearanceMode.Auto, AppearanceMode.Dark
        };

        private ResourceDictionary appearancePalette;
        private bool appearanceDark;
        private TextBox appearanceField;
        private ToggleButton[] appearanceButtons;
        private DispatcherTimer appearanceTimer;
        private bool appearanceRefreshing;

        // 外观开关只用矢量图标：白天=太阳，黑夜=月亮，自动=太阳+月亮组合。
        // 图标不依赖字体/emoji，颜色跟随按钮 Foreground（选中态由 AppearanceSegment 触发器切换）。
        private static readonly Geometry AppearanceSunDisc = AppearanceGeometry(
            "M 8,5.2 A 2.8,2.8 0 1 1 8,10.8 A 2.8,2.8 0 1 1 8,5.2 Z");
        private static readonly Geometry AppearanceSunRays = AppearanceGeometry(
            "M 8,3.6 L 8,1.6 M 12.4,8 L 14.4,8 M 8,12.4 L 8,14.4 M 3.6,8 L 1.6,8 " +
            "M 4.89,4.89 L 3.48,3.48 M 11.11,4.89 L 12.52,3.48 M 11.11,11.11 L 12.52,12.52 M 4.89,11.11 L 3.48,12.52");
        private static readonly Geometry AppearanceMoon = AppearanceCrescent(
            new Point(8.1, 8.0), 5.9, new Point(11.1, 6.2), 5.2);
        private static readonly Geometry AppearanceAutoSunDisc = AppearanceGeometry(
            "M 4.4,2.75 A 1.65,1.65 0 1 1 4.4,6.05 A 1.65,1.65 0 1 1 4.4,2.75 Z");
        private static readonly Geometry AppearanceAutoSunRays = AppearanceGeometry(
            "M 4.4,1.95 L 4.4,1 M 6.85,4.4 L 7.8,4.4 M 4.4,6.85 L 4.4,7.8 M 1.95,4.4 L 1,4.4 " +
            "M 2.67,2.67 L 2,2 M 6.13,2.67 L 6.8,2 M 6.13,6.13 L 6.8,6.8 M 2.67,6.13 L 2,6.8");
        private static readonly Geometry AppearanceAutoMoon = AppearanceCrescent(
            new Point(10.85, 11.0), 3.35, new Point(12.25, 9.6), 2.9);

        private static Geometry AppearanceGeometry(string data)
        {
            Geometry geometry = Geometry.Parse(data);
            geometry.Freeze();
            return geometry;
        }

        private static Geometry AppearanceCrescent(Point outerCenter, double outerRadius,
            Point cutCenter, double cutRadius)
        {
            var outer = new EllipseGeometry(outerCenter, outerRadius, outerRadius);
            var cut = new EllipseGeometry(cutCenter, cutRadius, cutRadius);
            var crescent = new CombinedGeometry(GeometryCombineMode.Exclude, outer, cut);
            crescent.Freeze();
            return crescent;
        }

        private static string AppearanceIconDescription(AppearanceMode mode)
        {
            switch (mode)
            {
                case AppearanceMode.Light: return "太阳";
                case AppearanceMode.Dark: return "月亮";
                default: return "太阳与月亮组合";
            }
        }

        private static FrameworkElement CreateAppearanceIcon(AppearanceMode mode)
        {
            // 固定 16×16 画布，按钮 34×24 的尺寸/间距与原来的文字段保持一致。
            var host = new Grid {
                Width = 16, Height = 16, HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center, SnapsToDevicePixels = true,
                UseLayoutRounding = true, IsHitTestVisible = false
            };
            switch (mode)
            {
                case AppearanceMode.Light:
                    host.Children.Add(AppearanceIconPath(AppearanceSunDisc, true, 0));
                    host.Children.Add(AppearanceIconPath(AppearanceSunRays, false, 1.6));
                    break;
                case AppearanceMode.Dark:
                    host.Children.Add(AppearanceIconPath(AppearanceMoon, true, 0));
                    break;
                default:
                    host.Children.Add(AppearanceIconPath(AppearanceAutoSunDisc, true, 0));
                    host.Children.Add(AppearanceIconPath(AppearanceAutoSunRays, false, 1.2));
                    host.Children.Add(AppearanceIconPath(AppearanceAutoMoon, true, 0));
                    break;
            }
            return host;
        }

        private static Path AppearanceIconPath(Geometry data, bool filled, double strokeThickness)
        {
            var path = new Path {
                Data = data, StrokeThickness = strokeThickness,
                StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
                StrokeLineJoin = PenLineJoin.Round, SnapsToDevicePixels = true, IsHitTestVisible = false
            };
            var foreground = new Binding("Foreground") {
                RelativeSource = new RelativeSource(RelativeSourceMode.FindAncestor, typeof(ToggleButton), 1)
            };
            if (filled)
                path.SetBinding(Shape.FillProperty, foreground);
            if (strokeThickness > 0)
                path.SetBinding(Shape.StrokeProperty, foreground);
            return path;
        }

        private static string AppearanceHint(AppearanceMode mode)
        {
            switch (mode)
            {
                case AppearanceMode.Light: return "始终使用白天外观";
                case AppearanceMode.Dark: return "始终使用黑夜外观";
                default: return "07:00 至 19:00 前使用白天外观，其余时间使用黑夜外观";
            }
        }

        // 调色板放在窗口级资源里，切换时整份替换；DynamicResource 会立即重绘整窗。
        // 应用级资源也同步一份：右键菜单、ToolTip、下拉浮层是独立 Popup 窗口，
        // 资源查找拿不到窗口级调色板，只能从应用级拿到当前明暗的同名画刷。
        private void InitializeAppearance()
        {
            appearanceDark = SettingsTheme.EffectiveDark;
            appearancePalette = SettingsTheme.CreatePalette(appearanceDark);
            Resources.MergedDictionaries.Add(appearancePalette);
            if (Application.Current != null)
                SettingsTheme.Apply(Application.Current, appearanceDark);

            // 隐藏控件只是把外观偏好接进现有的“字段变更 → 自动保存”通道，不参与布局。
            appearanceField = new TextBox { Text = SettingsTheme.ModeValue(SettingsTheme.Mode) };
            appearanceField.Visibility = Visibility.Collapsed;
            fields.Add("appearance", appearanceField);

            int tick = 20000;
            int.TryParse(Environment.GetEnvironmentVariable("SMARTZIP_THEME_TICK_MS"),
                NumberStyles.Integer, CultureInfo.InvariantCulture, out tick);
            if (tick < 100 || tick > 60000)
                tick = 20000;
            appearanceTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(tick) };
            appearanceTimer.Tick += (sender, args) =>
            {
                // 自动档到点切换；手动档不随时钟变化。
                if (SettingsTheme.Mode == AppearanceMode.Auto
                    && SettingsTheme.ShouldUseDark(AppearanceMode.Auto, SettingsTheme.Now()) != appearanceDark)
                    ApplyAppearance(SettingsTheme.ModeValue(AppearanceMode.Auto), false);
            };
            appearanceTimer.Start();
        }

        private FrameworkElement CreateAppearanceSwitch()
        {
            var frame = new Border {
                CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1),
                Padding = new Thickness(1), Margin = new Thickness(0, 0, 8, 0),
                VerticalAlignment = VerticalAlignment.Center
            };
            frame.SetResourceReference(Border.BorderBrushProperty, "ControlStroke");
            frame.SetResourceReference(Border.BackgroundProperty, "ControlFill");
            AutomationProperties.SetName(frame, "外观模式");

            var grid = new Grid();
            appearanceButtons = new ToggleButton[AppearanceModes.Length];
            for (int i = 0; i < AppearanceModes.Length; i++)
            {
                AppearanceMode mode = AppearanceModes[i];
                string label = SettingsTheme.ModeLabel(mode);
                var button = new ToggleButton {
                    Content = CreateAppearanceIcon(mode), MinWidth = 34, Height = 24, Padding = new Thickness(6, 0, 6, 0),
                    IsTabStop = true, Focusable = true, Cursor = Cursors.Hand,
                    ToolTip = label + "：" + AppearanceHint(mode)
                };
                button.Style = (Style)Application.Current.FindResource("AppearanceSegment");
                AutomationProperties.SetName(button, "外观：" + label);
                AutomationProperties.SetHelpText(button, AppearanceHint(mode));
                // 给自动化/测试一个非视觉的矢量图标标记，同时不改变按钮的可读名称。
                AutomationProperties.SetItemStatus(button, "矢量图标：" + AppearanceIconDescription(mode));
                // 用 Checked 而不是 Click：UI Automation 的 TogglePattern 只改 IsChecked，
                // 不会触发 Click；Checked 对鼠标、键盘和自动化都成立。
                AppearanceMode item = mode;
                button.Checked += (sender, args) =>
                {
                    if (!appearanceRefreshing)
                        ApplyAppearance(SettingsTheme.ModeValue(item), true);
                };
                button.Unchecked += (sender, args) =>
                {
                    if (!appearanceRefreshing)
                        RefreshAppearanceVisuals();
                };
                int index = i;
                button.PreviewKeyDown += (sender, args) => MoveAppearanceFocus(index, args);
                Grid.SetColumn(button, i);
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                grid.Children.Add(button);
                appearanceButtons[i] = button;
            }
            frame.Child = grid;
            RefreshAppearanceVisuals();
            return frame;
        }

        private void MoveAppearanceFocus(int index, KeyEventArgs args)
        {
            int next = index;
            if (args.Key == Key.Left)
                next = Math.Max(0, index - 1);
            else if (args.Key == Key.Right)
                next = Math.Min(appearanceButtons.Length - 1, index + 1);
            else
                return;
            if (next != index)
            {
                appearanceButtons[next].Focus();
                ApplyAppearance(SettingsTheme.ModeValue(AppearanceModes[next]), true);
            }
            args.Handled = true;
        }

        // value 为 ini 里的 light/auto/dark；persist=true 表示用户点击，需要经保存通道写回 ini。
        private void ApplyAppearance(string value, bool persist)
        {
            AppearanceMode mode = SettingsTheme.ParseMode(value);
            SettingsTheme.SetMode(mode);

            bool dark = SettingsTheme.ShouldUseDark(mode, SettingsTheme.Now());
            if (dark != appearanceDark)
            {
                appearanceDark = dark;
                if (appearancePalette != null)
                    Resources.MergedDictionaries.Remove(appearancePalette);
                appearancePalette = SettingsTheme.CreatePalette(dark);
                Resources.MergedDictionaries.Add(appearancePalette);
                if (Application.Current != null)
                    SettingsTheme.Apply(Application.Current, dark);
            }

            RefreshAppearanceVisuals();
            ApplyAppearanceChrome();

            if (!persist || appearanceField == null)
                return;
            string stored = SettingsTheme.ModeValue(mode);
            if (appearanceField.Text != stored)
                appearanceField.Text = stored;
        }

        private void OnAppearanceSettingReceived(string value)
        {
            ApplyAppearance(value, false);
        }

        private void RefreshAppearanceVisuals()
        {
            if (appearanceButtons == null)
                return;
            appearanceRefreshing = true;
            try
            {
                AppearanceMode mode = SettingsTheme.Mode;
                string effective = SettingsTheme.EffectiveDark ? "黑夜" : "白天";
                for (int i = 0; i < appearanceButtons.Length; i++)
                {
                    AppearanceMode item = AppearanceModes[i];
                    ToggleButton button = appearanceButtons[i];
                    if (button.IsChecked != (item == mode))
                        button.IsChecked = item == mode;
                    string state = item == mode ? "，已选中" : "";
                    AutomationProperties.SetHelpText(button,
                        AppearanceHint(item) + state + "；当前显示" + effective);
                }
            }
            finally
            {
                appearanceRefreshing = false;
            }
        }
    }
}
