using System;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;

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

        internal int Minimum { get; private set; }
        internal int Maximum { get; private set; }
        internal bool HasValidValue { get { int value; return TryGetValue(out value); } }

        internal SettingsNumberBox(int minimum, int maximum)
        {
            Minimum = minimum;
            Maximum = maximum;
            SetValue(HasSpinButtonsProperty, true);
            SetResourceReference(StyleProperty, typeof(TextBox));
            DataObject.AddPastingHandler(this, OnPasteText);
        }

        public override void OnApplyTemplate()
        {
            if (increase != null)
                increase.Click -= Increase;
            if (decrease != null)
                decrease.Click -= Decrease;
            base.OnApplyTemplate();
            increase = (RepeatButton)GetTemplateChild("SpinUp");
            decrease = (RepeatButton)GetTemplateChild("SpinDown");
            if (increase != null)
                increase.Click += Increase;
            if (decrease != null)
                decrease.Click += Decrease;
            UpdateSpinButtons();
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
            string input = args.Text ?? "";
            if (input.Any(c => c < '0' || c > '9'))
            {
                args.Handled = true;
                return;
            }
            if (IsAuto && AutoDisplayValue > 0 && input.Length > 0)
            {
                // 自动模式下本次输入直接替换自动等效值，不依赖当前光标或选区，
                // 避免出现“只能在 8 前面加数字”或拼成越界数值的情况。
                if (input == "0")
                {
                    SetStoredValue("0");
                }
                else
                {
                    settingStoredValue = true;
                    try
                    {
                        Text = input;
                        IsAuto = false;
                        CaretIndex = Text.Length;
                    }
                    finally
                    {
                        settingStoredValue = false;
                    }
                    UpdateSpinButtons();
                }
                args.Handled = true;
            }
        }

        private void OnPasteText(object sender, DataObjectPastingEventArgs args)
        {
            if (!IsAuto || AutoDisplayValue <= 0)
                return;
            args.CancelCommand();
            string value = "";
            if (args.DataObject.GetDataPresent(DataFormats.UnicodeText))
                value = (args.DataObject.GetData(DataFormats.UnicodeText) as string ?? "").Trim();
            if (value.Length == 0 || value.Any(c => c < '0' || c > '9'))
                return;
            if (value == "0")
            {
                SetStoredValue("0");
                return;
            }
            settingStoredValue = true;
            try
            {
                Text = value;
                IsAuto = false;
                CaretIndex = Text.Length;
            }
            finally
            {
                settingStoredValue = false;
            }
            UpdateSpinButtons();
        }

        protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs args)
        {
            base.OnGotKeyboardFocus(args);
            SelectAll();
        }

        protected override void OnPreviewMouseLeftButtonDown(MouseButtonEventArgs args)
        {
            // 自动模式下显示的是等效值；点击输入框即全选，输入新数字时直接替换，
            // 避免把新数字插入原值后面形成越界数值而被还原回自动值。
            // 点击右侧微调按钮时不能拦截，否则按钮收不到点击事件。
            if (IsAuto && AutoDisplayValue > 0 && !IsInsideSpinButton(args.OriginalSource as DependencyObject))
            {
                Focus();
                SelectAll();
                args.Handled = true;
                return;
            }
            base.OnPreviewMouseLeftButtonDown(args);
        }

        private bool IsInsideSpinButton(DependencyObject source)
        {
            while (source != null && source != this)
            {
                if (source is RepeatButton)
                    return true;
                source = source is Visual || source is System.Windows.Media.Media3D.Visual3D
                    ? VisualTreeHelper.GetParent(source)
                    : LogicalTreeHelper.GetParent(source);
            }
            return false;
        }

        protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs args)
        {
            base.OnLostKeyboardFocus(args);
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
