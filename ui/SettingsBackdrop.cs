using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace SmartZip.Settings
{
    // 一个套了自定义标题栏、可以铺满 Mica 的窗口骨架。正文放在 Body 里。
    internal sealed class ThemedWindowFrame
    {
        internal readonly Window Window;
        internal readonly ContentControl Body;
        internal readonly Grid Root;

        internal ThemedWindowFrame(Window window, ContentControl body, Grid root)
        {
            Window = window;
            Body = body;
            Root = root;
        }
    }

    // 把 Windows 11 的 Mica 系统背景铺到整个窗口上，并给工具窗口/对话框提供一致的标题栏。
    // Mica 只有在 Win11 22621+、系统透明效果开启、非高对比度、非远程桌面时才启用；
    // 其它情况（以及 DwmSetWindowAttribute 失败）安静退回原来的纯色背景。
    internal static class SettingsBackdrop
    {
        private enum DwmAttribute
        {
            UseImmersiveDarkMode = 20,
            WindowCornerPreference = 33,
            BorderColor = 34,
            SystemBackdropType = 38
        }

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, DwmAttribute attribute, ref int value, int size);

        private static readonly bool supported = DetectSupport();

        internal static bool IsSupported { get { return supported; } }

        // 给窗口接上 Mica。返回 true 表示系统背景已生效（窗口 Background 会被设为全透明）。
        internal static bool Enable(Window window)
        {
            if (!supported)
                return false;
            IntPtr handle = new WindowInteropHelper(window).Handle;
            if (handle == IntPtr.Zero)
                return false;
            try
            {
                int rounded = 2;
                DwmSetWindowAttribute(handle, DwmAttribute.WindowCornerPreference, ref rounded, sizeof(int));
                var chrome = WindowChrome.GetWindowChrome(window);
                if (chrome != null)
                    chrome.GlassFrameThickness = WindowChrome.GlassFrameCompleteThickness;
                int mica = 2;
                if (DwmSetWindowAttribute(handle, DwmAttribute.SystemBackdropType, ref mica, sizeof(int)) != 0)
                    return false;
                // 标题栏之外的所有非客户区也走 DWM，避免边角出现另一种底色。
                window.Background = Brushes.Transparent;
                SetDark(window);
                return true;
            }
            catch
            {
                return false;
            }
        }

        // Mica 的明暗由窗口的 immersive dark mode 决定，切换外观时要重新写一次。
        internal static void SetDark(Window window)
        {
            IntPtr handle = new WindowInteropHelper(window).Handle;
            if (handle == IntPtr.Zero)
                return;
            try
            {
                int dark = SettingsTheme.EffectiveDark ? 1 : 0;
                DwmSetWindowAttribute(handle, DwmAttribute.UseImmersiveDarkMode, ref dark, sizeof(int));
            }
            catch
            {
            }
        }

        internal static bool SetBorderColor(Window window, Color color)
        {
            IntPtr handle = new WindowInteropHelper(window).Handle;
            if (handle == IntPtr.Zero)
                return false;
            try
            {
                int colorRef = color.R | (color.G << 8) | (color.B << 16);
                return DwmSetWindowAttribute(handle, DwmAttribute.BorderColor, ref colorRef, sizeof(int)) == 0;
            }
            catch
            {
                return false;
            }
        }

        internal static int WindowsBuild()
        {
            try
            {
                using (var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
                {
                    int build;
                    return key != null && int.TryParse(Convert.ToString(key.GetValue("CurrentBuildNumber")), out build) ? build : 0;
                }
            }
            catch
            {
                return 0;
            }
        }

        private static bool TransparencyEnabled()
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(
                    @"SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
                {
                    object value = key == null ? null : key.GetValue("EnableTransparency");
                    return value == null || Convert.ToInt32(value) != 0;
                }
            }
            catch
            {
                return false;
            }
        }

        // Mica 需要 Win11 22621+；高对比度、远程桌面和关闭透明效果时都不应启用，
        // 否则正文会变成看不清的灰雾。
        private static bool DetectSupport()
        {
            try
            {
                if (WindowsBuild() < 22621)
                    return false;
                if (SystemParameters.HighContrast || Forms.SystemInformation.HighContrast)
                    return false;
                if (Forms.SystemInformation.TerminalServerSession)
                    return false;
                return TransparencyEnabled();
            }
            catch
            {
                return false;
            }
        }

        // 工具窗口和子对话框共用的窗口骨架：自定义标题栏 + WindowChrome 全玻璃。
        // 传进来的窗口需要已经设置好 Owner/Width/Height/SizeToContent 等属性。
        internal static ThemedWindowFrame Configure(Window window, string title, bool resizable, bool windowButtons)
        {
            window.WindowStyle = WindowStyle.None;
            window.ResizeMode = resizable ? ResizeMode.CanResize : ResizeMode.NoResize;
            window.SetResourceReference(Window.BackgroundProperty, "Canvas");
            window.SetResourceReference(Window.ForegroundProperty, "Ink");
            WindowChrome.SetWindowChrome(window, new WindowChrome
            {
                CaptionHeight = 0,
                GlassFrameThickness = new Thickness(0),
                ResizeBorderThickness = resizable ? SystemParameters.WindowResizeBorderThickness : new Thickness(0),
                UseAeroCaptionButtons = false,
                CornerRadius = new CornerRadius(8)
            });

            var root = new Grid();
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition());
            var bar = CreateTitleBar(window, title, windowButtons, resizable);
            root.Children.Add(bar);
            var body = new ContentControl
            {
                HorizontalContentAlignment = HorizontalAlignment.Stretch,
                VerticalContentAlignment = VerticalAlignment.Stretch,
                Focusable = false
            };
            Grid.SetRow(body, 1);
            root.Children.Add(body);

            var outline = new Border { Style = (Style)Application.Current.FindResource("WindowOutline") };
            Grid.SetRowSpan(outline, 2);
            Panel.SetZIndex(outline, 1);
            root.Children.Add(outline);
            window.Content = root;

            window.SourceInitialized += (sender, args) => Enable(window);
            return new ThemedWindowFrame(window, body, root);
        }

        internal static ThemedWindowFrame Create(Window owner, string title, double width, bool resizable, bool windowButtons, bool showInTaskbar)
        {
            var window = new Window
            {
                Title = title,
                Width = width,
                WindowStartupLocation = owner == null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner,
                FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI"),
                FontSize = 14,
                UseLayoutRounding = true,
                ShowInTaskbar = showInTaskbar
            };
            if (owner != null)
                window.Owner = owner;
            if (resizable)
            {
                window.MinWidth = Math.Min(420, SystemParameters.WorkArea.Width);
                window.MinHeight = Math.Min(280, SystemParameters.WorkArea.Height);
            }
            return Configure(window, title, resizable, windowButtons);
        }

        private static Border CreateTitleBar(Window window, string title, bool windowButtons, bool resizable)
        {
            var bar = new Border { Height = 36, Background = Brushes.Transparent };
            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition());
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var caption = new TextBlock
            {
                Text = title,
                FontSize = 13,
                VerticalAlignment = VerticalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis,
                Margin = new Thickness(14, 0, 10, 0)
            };
            caption.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
            var drag = new Border { Background = Brushes.Transparent, Child = caption, VerticalAlignment = VerticalAlignment.Stretch };
            AutomationProperties.SetName(drag, title);
            drag.MouseLeftButtonDown += (sender, args) =>
            {
                if (args.ClickCount == 2 && resizable)
                {
                    ToggleMaximize(window);
                    args.Handled = true;
                }
                else if (args.LeftButton == MouseButtonState.Pressed)
                {
                    try { window.DragMove(); }
                    catch (InvalidOperationException) { }
                }
            };
            grid.Children.Add(drag);

            var commands = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            if (windowButtons)
            {
                var minimize = CaptionButton("最小化", "\uE921", () => SystemCommands.MinimizeWindow(window), false);
                var maximize = CaptionButton("最大化", "\uE922", () => ToggleMaximize(window), false);
                window.StateChanged += (sender, args) =>
                {
                    bool maximized = window.WindowState == WindowState.Maximized;
                    ((TextBlock)maximize.Content).Text = maximized ? "\uE923" : "\uE922";
                    AutomationProperties.SetName(maximize, maximized ? "还原" : "最大化");
                };
                commands.Children.Add(minimize);
                commands.Children.Add(maximize);
            }
            commands.Children.Add(CaptionButton("关闭", "\uE8BB", () => window.Close(), true));
            Grid.SetColumn(commands, 1);
            grid.Children.Add(commands);
            bar.Child = grid;
            return bar;
        }

        private static Button CaptionButton(string name, string glyph, Action action, bool close)
        {
            var icon = new TextBlock
            {
                Text = glyph,
                FontSize = 10,
                FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center
            };
            var button = new Button
            {
                Content = icon,
                Width = 42,
                Height = 30,
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Center,
                IsTabStop = false,
                Focusable = false,
                Cursor = Cursors.Arrow
            };
            button.Style = (Style)Application.Current.FindResource(close ? "CaptionClose" : "CaptionButton");
            AutomationProperties.SetName(button, name);
            button.Click += (sender, args) => action();
            return button;
        }

        private static void ToggleMaximize(Window window)
        {
            if (window.ResizeMode != ResizeMode.CanResize)
                return;
            if (window.WindowState == WindowState.Maximized)
                SystemCommands.RestoreWindow(window);
            else
                SystemCommands.MaximizeWindow(window);
        }
    }
}
