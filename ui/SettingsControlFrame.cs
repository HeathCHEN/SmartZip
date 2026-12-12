using System.Windows;

namespace SmartZip.Settings
{
    // 共享按钮模板 ControlFrame 默认会画一条底部描边（WinUI 控件下边缘）。填充式按钮
    // （主操作/快速访问/已置顶）原先靠 BorderBrush 不是 ControlStroke 来避开它；改成
    // DynamicResource 后触发器无法再按画刷比较，因此用这个附加属性显式关掉。
    public static class SettingsControlFrame
    {
        public static readonly DependencyProperty ShowBottomEdgeProperty = DependencyProperty.RegisterAttached(
            "ShowBottomEdge", typeof(bool), typeof(SettingsControlFrame),
            new FrameworkPropertyMetadata(true));

        public static bool GetShowBottomEdge(DependencyObject element)
        {
            return (bool)element.GetValue(ShowBottomEdgeProperty);
        }

        public static void SetShowBottomEdge(DependencyObject element, bool value)
        {
            element.SetValue(ShowBottomEdgeProperty, value);
        }

        // 主操作按钮（实心强调面）在暗色下是浅色底 + 深色字，悬停/按下的叠加色
        // 必须用半透明黑而不是通用的半透明白，否则在浅底上完全看不出来。
        public static readonly DependencyProperty PrimaryProperty = DependencyProperty.RegisterAttached(
            "Primary", typeof(bool), typeof(SettingsControlFrame),
            new FrameworkPropertyMetadata(false));

        public static bool GetPrimary(DependencyObject element)
        {
            return (bool)element.GetValue(PrimaryProperty);
        }

        public static void SetPrimary(DependencyObject element, bool value)
        {
            element.SetValue(PrimaryProperty, value);
        }
    }
}
