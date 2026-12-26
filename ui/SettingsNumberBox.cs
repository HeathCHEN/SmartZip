using System;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace SmartZip.Settings
{
    public sealed class SettingsNumberBox : TextBox
    {
        public static readonly DependencyProperty HasSpinButtonsProperty = DependencyProperty.RegisterAttached(
            "HasSpinButtons", typeof(bool), typeof(SettingsNumberBox), new FrameworkPropertyMetadata(false));
        public static readonly DependencyProperty IsAutoProperty = DependencyProperty.Register(
            "IsAuto", typeof(bool), typeof(SettingsNumberBox), new FrameworkPropertyMetadata(false));

        public bool IsAuto
        {
            get { return (bool)GetValue(IsAutoProperty); }
            private set { SetValue(IsAutoProperty, value); }
        }

        // 原始值 0 表示自动时，界面上显示一个具体的等效值并标注 auto；保存仍写回 0。
        internal int AutoDisplayValue { get; set; }
        private bool settingStoredValue;

        public static bool GetHasSpinButtons(DependencyObject target)
        {
            return (bool)target.GetValue(HasSpinButtonsProperty);
        }

        private RepeatButton increase;
        private RepeatButton decrease;
        private Popup spinPopup;
        private Window popupOwner;

        internal int Minimum { get; private set; }
        internal int Maximum { get; private set; }
        internal bool HasValidValue { get { int value; return TryGetValue(out value); } }

        internal SettingsNumberBox(int minimum, int maximum)
        {
            Minimum = minimum;
            Maximum = maximum;
            SetValue(HasSpinButtonsProperty, true);
            SetResourceReference(StyleProperty, typeof(TextBox));
        }

        public override void OnApplyTemplate()
        {
            CloseSpinPopup();
            if (increase != null)
                increase.Click -= Increase;
            if (decrease != null)
                decrease.Click -= Decrease;
            base.OnApplyTemplate();
            spinPopup = (Popup)GetTemplateChild("SpinPopup");
            increase = (RepeatButton)GetTemplateChild("SpinUp");
            decrease = (RepeatButton)GetTemplateChild("SpinDown");
            if (increase != null)
                increase.Click += Increase;
            if (decrease != null)
                decrease.Click += Decrease;
            UpdateSpinButtons();
            if (IsKeyboardFocused)
                OpenSpinPopup();
        }

        internal void SetStoredValue(string stored)
        {
            bool auto = AutoDisplayValue > 0 && stored == "0";
            settingStoredValue = true;
            try
            {
                Text = auto ? AutoDisplayValue.ToString(CultureInfo.InvariantCulture) : (stored ?? "");
                IsAuto = auto;
            }
            finally
            {
                settingStoredValue = false;
            }
            UpdateSpinButtons();
        }

        internal string GetStoredValue()
        {
            if (IsAuto && AutoDisplayValue > 0)
                return "0";
            return Text;
        }

        protected override void OnTextChanged(TextChangedEventArgs args)
        {
            base.OnTextChanged(args);
            if (!settingStoredValue && AutoDisplayValue > 0)
            {
                if (Text.Trim() == "0")
                {
                    // 输入 0 视为切回自动模式，立即显示等效值与 auto 标记。
                    settingStoredValue = true;
                    try
                    {
                        Text = AutoDisplayValue.ToString(CultureInfo.InvariantCulture);
                        IsAuto = true;
                    }
                    finally
                    {
                        settingStoredValue = false;
                    }
                }
                else if (IsAuto)
                {
                    IsAuto = false;
                }
            }
            UpdateSpinButtons();
        }

        protected override void OnPreviewTextInput(TextCompositionEventArgs args)
        {
            base.OnPreviewTextInput(args);
            args.Handled |= args.Text.Any(c => c < '0' || c > '9');
        }

        protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs args)
        {
            base.OnGotKeyboardFocus(args);
            SelectAll();
            OpenSpinPopup();
        }

        protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs args)
        {
            CloseSpinPopup();
            base.OnLostKeyboardFocus(args);
        }

        private void OpenSpinPopup()
        {
            if (spinPopup == null || popupOwner != null)
                return;
            popupOwner = Window.GetWindow(this);
            if (popupOwner == null)
                return;
            popupOwner.LocationChanged += PositionSpinPopup;
            LayoutUpdated += PositionSpinPopup;
            PositionSpinPopup(this, EventArgs.Empty);
        }

        private void CloseSpinPopup()
        {
            if (popupOwner == null)
                return;
            popupOwner.LocationChanged -= PositionSpinPopup;
            LayoutUpdated -= PositionSpinPopup;
            popupOwner = null;
            spinPopup.IsOpen = false;
        }

        private void PositionSpinPopup(object sender, EventArgs args)
        {
            if (!IsVisible || PresentationSource.FromVisual(this) == null)
                return;

            // AbsolutePoint uses screen pixels. Changing the anchor also repositions an open popup.
            spinPopup.Child.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            Size popupSize = spinPopup.Child.DesiredSize;
            double top = (ActualHeight - popupSize.Height) / 2;
            var anchor = PointToScreen(new Point(ActualWidth + 2, top));
            var rightEdge = PointToScreen(new Point(ActualWidth + popupSize.Width + 2, top));
            var screenPoint = new System.Drawing.Point((int)anchor.X, (int)anchor.Y);
            if (rightEdge.X > System.Windows.Forms.Screen.FromPoint(screenPoint).WorkingArea.Right)
                anchor = PointToScreen(new Point(-popupSize.Width - 2, top));
            spinPopup.PlacementRectangle = new Rect(anchor, new Size());
            spinPopup.IsOpen = true;
        }

        protected override void OnPreviewKeyDown(KeyEventArgs args)
        {
            base.OnPreviewKeyDown(args);
            if (args.Handled || Keyboard.Modifiers != ModifierKeys.None)
                return;
            switch (args.Key)
            {
                case Key.Up: Step(1); break;
                case Key.Down: Step(-1); break;
                case Key.PageUp: Step(10); break;
                case Key.PageDown: Step(-10); break;
                default: return;
            }
            args.Handled = true;
        }

        protected override void OnPreviewMouseWheel(MouseWheelEventArgs args)
        {
            base.OnPreviewMouseWheel(args);
            if (!args.Handled && IsKeyboardFocused)
                args.Handled = Step(Math.Sign(args.Delta));
        }

        private bool TryGetValue(out int value)
        {
            return int.TryParse(Text, out value) && value >= Minimum && value <= Maximum;
        }

        private void UpdateSpinButtons()
        {
            int value;
            bool valid = TryGetValue(out value);
            if (increase != null)
                increase.IsEnabled = valid && value < Maximum;
            if (decrease != null)
                decrease.IsEnabled = valid && value > Minimum;
        }

        private void Increase(object sender, RoutedEventArgs args) { Step(1); }
        private void Decrease(object sender, RoutedEventArgs args) { Step(-1); }

        private bool Step(int amount)
        {
            int value;
            if (!TryGetValue(out value))
                return false;
            int next = (int)Math.Max(Minimum, Math.Min(Maximum, (long)value + amount));
            if (next == value)
                return false;
            Text = next.ToString(CultureInfo.InvariantCulture);
            SelectAll();
            return true;
        }
    }
}
