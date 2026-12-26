using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace SmartZip.Settings
{
    /// <summary>
    /// 让页面内嵌的列表/文本框滚到顶或底后，继续把滚轮交给外层页面 ScrollViewer。
    /// 统一处理分数 DPI 下 VerticalOffset 与 ScrollableHeight 的舍入误差。
    /// </summary>
    internal static class SettingsWheelHandoff
    {
        private const double EdgeTolerance = 1.0;

        internal static void Attach(FrameworkElement inner, ScrollViewer outer)
        {
            if (inner == null || outer == null)
                return;
            inner.AddHandler(UIElement.PreviewMouseWheelEvent,
                new MouseWheelEventHandler((sender, args) =>
                {
                    if (args.Handled || outer.ScrollableHeight <= 0)
                        return;
                    ScrollViewer scroll = FindInnerScroll(inner, args.OriginalSource as DependencyObject);
                    if (scroll != null)
                    {
                        bool atTop = scroll.VerticalOffset <= EdgeTolerance;
                        bool atBottom = scroll.VerticalOffset >= scroll.ScrollableHeight - EdgeTolerance;
                        if ((args.Delta > 0 && !atTop) || (args.Delta < 0 && !atBottom))
                            return;
                    }
                    bool outerAtTop = outer.VerticalOffset <= EdgeTolerance;
                    bool outerAtBottom = outer.VerticalOffset >= outer.ScrollableHeight - EdgeTolerance;
                    if ((args.Delta > 0 && outerAtTop) || (args.Delta < 0 && outerAtBottom))
                        return;
                    args.Handled = true;
                    outer.RaiseEvent(new MouseWheelEventArgs(args.MouseDevice, args.Timestamp, args.Delta) {
                        RoutedEvent = Mouse.MouseWheelEvent
                    });
                }), true);
        }

        private static ScrollViewer FindInnerScroll(DependencyObject inner, DependencyObject source)
        {
            while (source != null)
            {
                var scroll = source as ScrollViewer;
                if (scroll != null && scroll != inner)
                    return scroll;
                if (source == inner)
                    break;
                source = source is Visual || source is System.Windows.Media.Media3D.Visual3D
                    ? VisualTreeHelper.GetParent(source)
                    : LogicalTreeHelper.GetParent(source);
            }
            if (inner is TextBox)
            {
                var box = (TextBox)inner;
                return box.Template == null ? null : box.Template.FindName("PART_ContentHost", box) as ScrollViewer;
            }
            return null;
        }
    }
}
