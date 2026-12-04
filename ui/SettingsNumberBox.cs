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

        protected override void OnTextChanged(TextChangedEventArgs args)
        {
            base.OnTextChanged(args);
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
