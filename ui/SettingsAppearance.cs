using System;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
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

        private static string AppearanceGlyph(AppearanceMode mode)
        {
            switch (mode)
            {
                case AppearanceMode.Light: return "白天";
                case AppearanceMode.Dark: return "黑夜";
                default: return "自动";
            }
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
                var button = new ToggleButton {
                    Content = AppearanceGlyph(mode), MinWidth = 34, Height = 24, Padding = new Thickness(6, 0, 6, 0),
                    FontSize = 12, FontWeight = FontWeights.Medium, IsTabStop = true, Focusable = true, Cursor = Cursors.Hand
                };
                button.Style = (Style)Application.Current.FindResource("AppearanceSegment");
                AutomationProperties.SetName(button, "外观：" + AppearanceGlyph(mode));
                AutomationProperties.SetHelpText(button, AppearanceHint(mode));
                button.ToolTip = AppearanceHint(mode);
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
