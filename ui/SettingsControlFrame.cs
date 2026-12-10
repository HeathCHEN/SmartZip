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
    }
}
