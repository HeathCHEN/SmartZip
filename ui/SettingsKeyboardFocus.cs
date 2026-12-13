using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace SmartZip.Settings
{
    // 只听键盘导航（Tab / 方向键）把焦点移到勾选框时显示焦点圈。
    // WPF 的 IsKeyboardFocused 无法区分“鼠标点选”和“Tab 导航”：鼠标点选同样会给
    // 勾选框键盘焦点，所以旧模板点完一直留着蓝圈。这里记录“最近一次焦点移动是否由
    // 键盘导航触发”，再用附加属性驱动模板里的 FocusRing；鼠标按下后不再显示。
    internal static class SettingsKeyboardFocus
    {
        internal static readonly DependencyProperty ShowRingProperty =
            DependencyProperty.RegisterAttached("ShowRing", typeof(bool), typeof(SettingsKeyboardFocus),
                new FrameworkPropertyMetadata(false));

        // Tab/方向键把键盘导航状态置真，直到下一次鼠标按下。WPF 的 Tab 焦点移动发生在
        // 路由事件处理之前，GotKeyboardFocus 可能先于 PreviewKeyDown 到达，所以这里不能
        // 在每次焦点变化后立刻清零，否则键盘聚焦永远不会显示焦点圈。
        private static bool keyboardNavigation;

        static SettingsKeyboardFocus()
        {
            // handledEventsToo: 即使子控件/键盘导航把 Tab/方向键标记为已处理，也要记录来源。
            EventManager.RegisterClassHandler(typeof(UIElement), Keyboard.PreviewKeyDownEvent,
                new KeyEventHandler(OnPreviewKeyDown), true);
            EventManager.RegisterClassHandler(typeof(UIElement), Mouse.PreviewMouseDownEvent,
                new MouseButtonEventHandler(OnPreviewMouseDown), true);
            EventManager.RegisterClassHandler(typeof(UIElement), Keyboard.GotKeyboardFocusEvent,
                new KeyboardFocusChangedEventHandler(OnGotKeyboardFocus), true);
        }

        // 触发静态构造，保证类处理器在第一个窗口显示前就挂上。
        internal static void Initialize()
        {
        }

        internal static bool GetShowRing(DependencyObject element)
        {
            return (bool)element.GetValue(ShowRingProperty);
        }

        internal static void SetShowRing(DependencyObject element, bool value)
        {
            element.SetValue(ShowRingProperty, value);
        }

        private static void OnPreviewKeyDown(object sender, KeyEventArgs e)
        {
            switch (e.Key)
            {
                case Key.Tab:
                case Key.Left:
                case Key.Right:
                case Key.Up:
                case Key.Down:
                    keyboardNavigation = true;
                    // 兼容 Tab 已先完成焦点移动的时序：当前焦点就在勾选框上时立即补圈。
                    var focused = Keyboard.FocusedElement as CheckBox;
                    if (focused != null)
                        SetShowRing(focused, true);
                    break;
            }
        }

        private static void OnPreviewMouseDown(object sender, MouseButtonEventArgs e)
        {
            keyboardNavigation = false;
            // 之前用键盘导航停在勾选框上的圈，鼠标一按就收掉。
            var focused = Keyboard.FocusedElement as UIElement;
            if (focused != null)
                SetShowRing(focused, false);
        }

        private static void OnGotKeyboardFocus(object sender, KeyboardFocusChangedEventArgs e)
        {
            var oldFocus = e.OldFocus as UIElement;
            if (oldFocus != null)
                SetShowRing(oldFocus, false);
            var newFocus = e.NewFocus as UIElement;
            if (newFocus != null)
                SetShowRing(newFocus, keyboardNavigation && newFocus is CheckBox);
        }
    }
}
