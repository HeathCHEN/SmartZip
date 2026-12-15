using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Media;

namespace SmartZip.Settings
{
    internal enum AppearanceMode
    {
        Auto,
        Light,
        Dark
    }

    // 设置窗口的外观调色板与自动时段。调色板放在窗口级资源里：DynamicResource 能随资源替换
    // 立即重绘，而应用级资源会在使用时冻结画刷，无法原地改色。工具窗口/对话框各自 Attach
    // 一份当前调色板，未附加时退回 SettingsStyles.xaml 里的浅色默认值。
    internal static class SettingsTheme
    {
        private sealed class Entry
        {
            internal readonly string Key;
            internal readonly Color Light;
            internal readonly Color Dark;

            internal Entry(string key, string light, string dark)
            {
                Key = key;
                Light = Parse(light);
                Dark = Parse(dark);
            }

            private static Color Parse(string value)
            {
                return (Color)ColorConverter.ConvertFromString(value);
            }
        }

        // 前 21 项与 SettingsStyles.xaml 的浅色画刷保持一致；其余是原先散落在模板里的硬编码色。
        private static readonly Entry[] Entries = new Entry[]
        {
            new Entry("Canvas", "#F3F3F3", "#1B1B1B"),
            new Entry("WindowFrame", "#949494", "#3C3C3C"),
            // 卡片/表格等大块表面改成半透明：Mica 从整窗透上来，同时保留卡片和页面的层次。
            // 数值经过实测：45% 左右刚好让正文也能看到和标题栏同量级的淡淡壁纸色。
            new Entry("Surface", "#73FFFFFF", "#73282828"),
            new Entry("Card", "#73FFFFFF", "#732E2E2E"),
            // 浮层专用：Popup 是独立窗口，没有整窗 Mica 可透，必须接近不透明（98%）。
            new Entry("PopupFill", "#FAFFFFFF", "#FA2B2B2B"),
            new Entry("PopupBorder", "#C9C9C9", "#5A5A5A"),
            new Entry("Ink", "#1A1A1A", "#F2F2F2"),
            new Entry("Muted", "#616161", "#B0B0B0"),
            new Entry("Line", "#DEDEDE", "#3A3A3A"),
            // 暗色强调面统一成浅白 #F7F7F7（比 #EDEDED 略亮：禁用态整体 45% 透明度叠在
            // 最深的 #1B1B1B 上时，深色字对比度仍能保持 ≥4.5:1）。反白文字用 OnAccent。
            new Entry("Accent", "#30343C", "#F7F7F7"),
            new Entry("OnAccent", "#FFFFFF", "#000000"),
            new Entry("AccentHover", "#0F000000", "#1A000000"),
            new Entry("AccentPressed", "#17000000", "#33000000"),
            new Entry("IconAccent", "#17678D", "#E8E8E8"),
            new Entry("PinAccent", "#006FC7", "#E8E8E8"),
            // 导航图标：暗色未选中浅灰、选中纯白；亮色两者都用原来的深蓝，外观不变。
            new Entry("NavIcon", "#17678D", "#9A9A9A"),
            new Entry("NavIconSelected", "#17678D", "#FFFFFF"),
            // 文本选择高亮不能再用 IconAccent（暗色会变成白色，白底白字看不见）；单独给中性灰。
            new Entry("SelectionBrush", "#17678D", "#4D4D4D"),
            new Entry("Validation", "#A4262C", "#FF99A4"),
            new Entry("PathValid", "#107C10", "#6CCB7A"),
            new Entry("ControlFill", "#B3FFFFFF", "#26FFFFFF"),
            new Entry("ControlFillHover", "#80FFFFFF", "#33FFFFFF"),
            new Entry("ControlFillPressed", "#35F5F5F5", "#1AFFFFFF"),
            new Entry("ControlFillDisabled", "#4DFFFFFF", "#14FFFFFF"),
            new Entry("ControlStroke", "#18000000", "#1FFFFFFF"),
            // 底边是控件下沿的 1px 描边：亮色用深黑影（现在的样子），暗色不能再用白色高光，
            // 否则每个按钮底部都有一条亮白边；改成比控件面更暗的半透明黑影，看起来像自然下沉。
            new Entry("ControlBottomStroke", "#66000000", "#59000000"),
            new Entry("TextDisabled", "#5C000000", "#70FFFFFF"),
            new Entry("SubtleHover", "#0F000000", "#14FFFFFF"),
            new Entry("SubtlePressed", "#17000000", "#22FFFFFF"),
            new Entry("BadgeFill", "#DAEAF1", "#2B2B2B"),
            new Entry("QuickFill", "#23FFFFFF", "#14FFFFFF"),
            new Entry("CheckRing", "#A61A1A1A", "#A6F2F2F2"),
            new Entry("CheckRingHover", "#E61A1A1A", "#E6F2F2F2"),
            new Entry("CheckRingOnSelected", "#F2FFFFFF", "#F2FFFFFF"),
            new Entry("CheckHaloOnSelected", "#B3FFFFFF", "#B3FFFFFF"),
            new Entry("SwitchTrackBorder", "#777B7B", "#8A8A8A"),
            new Entry("SwitchTrackFill", "#16FFFFFF", "#22FFFFFF"),
            new Entry("SwitchThumb", "#616565", "#D0D0D0"),
            new Entry("FocusRing", "#17678D", "#E8E8E8"),
            // 分段控件（白天/自动/黑夜图标）和苹果风开关：亮色保持原来的深炭底/浅色图标，
            // 暗色改成白色系（白底 + 深色图标、白轨道 + 深圆钮），不再出现蓝色。
            new Entry("SegmentFill", "#30343C", "#EDEDED"),
            new Entry("SegmentInk", "#FFFFFF", "#1A1A1A"),
            new Entry("SegmentHover", "#0F000000", "#1AFFFFFF"),
            new Entry("SegmentFocusOnFill", "#17678D", "#1A1A1A"),
            new Entry("SwitchOnFill", "#30343C", "#E6E6E6"),
            new Entry("SwitchOnBorder", "#30343C", "#E6E6E6"),
            new Entry("SwitchOnThumb", "#FFFFFF", "#1F1F1F"),
            new Entry("NavSelected", "#1027282B", "#26FFFFFF"),
            new Entry("NavHover", "#0B27282B", "#18FFFFFF"),
            new Entry("CloseHover", "#C42B1C", "#C42B1C"),
            new Entry("ClosePressed", "#A32419", "#A32419"),
            new Entry("FieldFill", "#FCFCFC", "#262626"),
            new Entry("FieldFillFocus", "#FFFFFF", "#2E2E2E"),
            new Entry("ScrollThumb", "#AD616362", "#AD9A9A9A"),
            new Entry("ScrollThumbHover", "#8A555756", "#C8AEAEAE"),
            new Entry("ScrollThumbPressed", "#C9464948", "#E0C8C8C8"),
            new Entry("ScrollRail", "#0A000000", "#14FFFFFF"),
            new Entry("GridFill", "#66F3F5F7", "#66232323"),
            new Entry("GridBorder", "#E6EBEF", "#3A3A3A"),
            new Entry("GridLine", "#EEF0F2", "#333333"),
            new Entry("GridRowHover", "#F3F6F8", "#2F2F2F"),
            new Entry("GridRowSelected", "#ECF3F8", "#343434"),
            new Entry("GridRowFocus", "#E2EFF8", "#3E3E3E"),
            new Entry("GridMarker", "#78A4BD", "#9A9A9A"),
            new Entry("StatusOk", "#24634A", "#6CCB7A"),
            new Entry("StageTrack", "#EEF2F4", "#2F2F2F"),
            // 瀑布图的“成功/排队”原来是蓝色系；暗色改成深浅两种中性灰，
            // 橙（最耗时）/黄（等待）/红（失败）语义色保持不变。
            new Entry("StageOk", "#2C7DA0", "#B8B8B8"),
            new Entry("StageGroup", "#9DBECC", "#5E5E5E"),
            new Entry("StageLongest", "#C46A0A", "#F0A33C"),
            new Entry("StageCancel", "#8C9199", "#9A9A9A"),
            new Entry("StageWait", "#B47100", "#E0A24A"),
            new Entry("StageUnknown", "#A0A4A8", "#7C7C7C")
        };

        private static readonly string ClockFile = Environment.GetEnvironmentVariable("SMARTZIP_CLOCK_FILE");

        internal static AppearanceMode Mode { get; private set; }

        static SettingsTheme()
        {
            Mode = AppearanceMode.Auto;
        }

        internal static ResourceDictionary CreatePalette(bool dark)
        {
            var dictionary = new ResourceDictionary();
            foreach (var entry in Entries)
                dictionary[entry.Key] = new SolidColorBrush(dark ? entry.Dark : entry.Light);
            // 解压前预览的文件树、以及任何仍走系统选择色的控件：暗色下系统的“选中行”
            // 是 Windows 蓝 #0078D7，这里统一覆写成中性灰（亮色不设置，保持系统原色）。
            if (dark)
            {
                var selection = new SolidColorBrush((Color)ColorConverter.ConvertFromString("#3A3A3A"));
                var selectionText = new SolidColorBrush((Color)ColorConverter.ConvertFromString("#F2F2F2"));
                dictionary[SystemColors.HighlightBrushKey] = selection;
                dictionary[SystemColors.HighlightTextBrushKey] = selectionText;
                dictionary[SystemColors.InactiveSelectionHighlightBrushKey] = new SolidColorBrush((Color)ColorConverter.ConvertFromString("#333333"));
                dictionary[SystemColors.InactiveSelectionHighlightTextBrushKey] = selectionText;
            }
            return dictionary;
        }

        internal static void Attach(Window window)
        {
            window.Resources.MergedDictionaries.Add(CreatePalette(EffectiveDark));
        }

        // 预览等工具窗口在构造前直接覆盖应用级画刷，保证代码里 ToolBrush() 取到当前主题。
        internal static void Apply(Application app, bool dark)
        {
            ResourceDictionary palette = CreatePalette(dark);
            foreach (object key in palette.Keys)
                app.Resources[key] = palette[key];
        }

        internal static bool EffectiveDark
        {
            get { return ShouldUseDark(Mode, Now()); }
        }

        // 测试可注入时钟：SMARTZIP_CLOCK_FILE 每行一个本地时间（如 2026-12-11T06:59:00）。
        // 生产环境没有该变量时使用本机时钟；不会改系统时间。
        internal static DateTime Now()
        {
            if (!string.IsNullOrEmpty(ClockFile))
            {
                try
                {
                    string text = File.ReadAllText(ClockFile).Trim();
                    DateTime parsed;
                    if (DateTime.TryParse(text, CultureInfo.InvariantCulture,
                        DateTimeStyles.AssumeLocal, out parsed))
                        return parsed;
                }
                catch (IOException) { }
                catch (ArgumentException) { }
            }
            return DateTime.Now;
        }

        internal static bool IsDay(DateTime time)
        {
            TimeSpan value = time.TimeOfDay;
            return value >= TimeSpan.FromHours(7) && value < TimeSpan.FromHours(19);
        }

        internal static bool ShouldUseDark(AppearanceMode mode, DateTime time)
        {
            return mode == AppearanceMode.Dark || (mode == AppearanceMode.Auto && !IsDay(time));
        }

        internal static AppearanceMode ParseMode(string value)
        {
            if (string.Equals(value, "light", StringComparison.OrdinalIgnoreCase))
                return AppearanceMode.Light;
            if (string.Equals(value, "dark", StringComparison.OrdinalIgnoreCase))
                return AppearanceMode.Dark;
            return AppearanceMode.Auto;
        }

        internal static string ModeValue(AppearanceMode mode)
        {
            switch (mode)
            {
                case AppearanceMode.Light: return "light";
                case AppearanceMode.Dark: return "dark";
                default: return "auto";
            }
        }

        internal static string ModeLabel(AppearanceMode mode)
        {
            switch (mode)
            {
                case AppearanceMode.Light: return "白天";
                case AppearanceMode.Dark: return "黑夜";
                default: return "自动";
            }
        }

        internal static void SetMode(AppearanceMode mode)
        {
            Mode = mode;
        }

        internal static Color ColorOf(Window window, string key)
        {
            var brush = window.TryFindResource(key) as SolidColorBrush;
            if (brush != null)
                return brush.Color;
            foreach (var entry in Entries)
                if (entry.Key == key)
                    return entry.Light;
            return Colors.Transparent;
        }
    }
}
