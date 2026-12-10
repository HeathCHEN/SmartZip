using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private static TextBox EntryField(Panel content, string label, string value)
        {
            var title = Text(label);
            title.Margin = new Thickness(0, content.Children.Count == 0 ? 0 : 10, 0, 0);
            content.Children.Add(title);
            var input = new TextBox { Text = value, Margin = new Thickness(0, 6, 0, 0) };
            AutomationProperties.SetName(input, label);
            content.Children.Add(input);
            return input;
        }

        private bool ShowEntryEditor(string title, StackPanel content, Control first, Func<string> validate, string confirmLabel = "保存")
        {
            var dialog = new Window {
                Owner = this, Title = title,
                WindowStartupLocation = WindowStartupLocation.CenterOwner,
                ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false, SizeToContent = SizeToContent.Height,
                Width = 440, FontFamily = FontFamily, FontSize = FontSize
            };
            dialog.SetResourceReference(Window.BackgroundProperty, "Canvas");
            dialog.SetResourceReference(Window.ForegroundProperty, "Ink");
            // 对话框是独立窗口，需要单独挂一份当前外观调色板。
            SettingsTheme.Attach(dialog);
            var error = Text("", 13);
            error.Margin = new Thickness(0, 6, 0, 0);
            error.SetResourceReference(TextBlock.ForegroundProperty, "Validation");
            error.Visibility = Visibility.Collapsed;
            content.Children.Add(error);

            var save = Button(confirmLabel, () =>
            {
                string problem = validate();
                if (problem != null)
                {
                    error.Text = problem;
                    error.Visibility = Visibility.Visible;
                    first.Focus();
                    return;
                }
                dialog.DialogResult = true;
            });
            save.IsDefault = true;
            save.Style = (Style)Application.Current.FindResource("PrimaryButton");
            var cancel = new Button { Content = "取消", IsCancel = true, Margin = new Thickness(6, 0, 0, 0) };
            var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(0, 13, 0, 0) };
            actions.Children.Add(cancel);
            actions.Children.Add(save);
            content.Children.Add(actions);
            content.Margin = new Thickness(18);
            dialog.Content = content;
            dialog.Loaded += (sender, args) =>
            {
                Keyboard.Focus(first);
                var textBox = first as TextBox;
                if (textBox != null)
                    textBox.SelectAll();
            };
            return dialog.ShowDialog() == true;
        }
    }
}
