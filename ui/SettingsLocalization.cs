using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private TextBox languageField;
        private readonly System.Collections.Generic.List<ToggleButton> languageButtons = new System.Collections.Generic.List<ToggleButton>();
        private bool languageRefreshing;
        private double languageButtonTargetWidth = -1;
        private DispatcherTimer localizationTimer;

        private void InitializeLanguageField()
        {
            if (languageField != null)
                return;
            languageField = new TextBox { Text = Localization.Current, Visibility = Visibility.Collapsed };
            fields.Add("language", languageField);
        }

        private void InitializeLocalization()
        {
            InitializeLanguageField();
            localizationTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(200) };
            localizationTimer.Tick += (sender, args) => ApplyLocalizationCore();
            localizationTimer.Start();
            ApplyLocalizationCore();
        }

        private void ApplyLocalizationCore()
        {
            try
            {
                RenderUpdateStatus();
                Localization.ApplyTree(this);
                foreach (var page in pages)
                    if (page.Content != null)
                        Localization.ApplyTree(page.Content);
                if (searchPopup != null && searchPopup.Child is DependencyObject)
                    Localization.ApplyTree(searchPopup.Child as DependencyObject);
                if (taskDetailText != null)
                    taskDetailText.Text = Localization.TranslateDetail(taskDetailOriginal);
                if (watchLogView != null)
                    watchLogView.RefreshLocalization();
                RefreshLanguageControls();
                UpdateLanguageButtonWidths();
            }
            catch
            {
            }
        }

        private void SetLanguage(string code, bool persist)
        {
            string normalized = Localization.Normalize(code);
            if (persist && languageField != null && languageField.Text != normalized)
                languageField.Text = normalized;
            if (Localization.Current != normalized)
            {
                Localization.SetCurrent(normalized);
                if (!string.IsNullOrEmpty(installedVersion))
                    PopulateReleaseNotes(installedVersion);
            }
            RefreshLanguageControls();
            ApplyLocalizationCore();
            if (settingsSearch != null && settingsSearch.Text.Length > 0)
                RefreshSearch();
        }

        private void OnLanguageSettingReceived(string value)
        {
            SetLanguage(value, false);
        }

        private void RefreshLanguageControls()
        {
            languageRefreshing = true;
            try
            {
                foreach (var button in languageButtons)
                {
                    string code = button.Tag as string ?? Localization.Chinese;
                    button.IsChecked = code == Localization.Current;
                }
            }
            finally
            {
                languageRefreshing = false;
            }
        }

        private void UpdateLanguageButtonWidths()
        {
            if (pinButton == null)
                return;
            double width = pinButton.ActualWidth;
            if (width <= 0)
                return;
            if (Math.Abs(languageButtonTargetWidth - width) < 0.05)
                return;
            languageButtonTargetWidth = width;
            foreach (var button in languageButtons)
            {
                button.Width = width;
                button.MinWidth = width;
            }
        }

        private ToggleButton LanguageButton(string label, string tooltip, string code)
        {
            var button = new ToggleButton {
                Content = label, Height = 24, Padding = new Thickness(10, 0, 10, 0),
                HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center,
                IsTabStop = true, Focusable = true, Cursor = Cursors.Hand, Tag = code,
                ToolTip = tooltip
            };
            button.Style = (Style)Application.Current.FindResource("AppearanceSegment");
            AutomationProperties.SetName(button, tooltip);
            button.Checked += (sender, args) =>
            {
                if (!languageRefreshing)
                    SetLanguage(code, true);
            };
            button.Unchecked += (sender, args) =>
            {
                if (!languageRefreshing)
                    RefreshLanguageControls();
            };
            languageButtons.Add(button);
            return button;
        }

        private FrameworkElement BuildLanguageButtonsFrame(bool vertical)
        {
            var frame = new Border {
                CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1), Padding = new Thickness(1),
                HorizontalAlignment = vertical ? HorizontalAlignment.Stretch : HorizontalAlignment.Left
            };
            frame.SetResourceReference(Border.BorderBrushProperty, "ControlStroke");
            frame.SetResourceReference(Border.BackgroundProperty, "ControlFill");
            AutomationProperties.SetName(frame, "语言切换");
            var chinese = LanguageButton("简体中文", "语言：简体中文", Localization.Chinese);
            var english = LanguageButton("English", "语言：English", Localization.English);
            if (vertical)
            {
                chinese.HorizontalAlignment = HorizontalAlignment.Center;
                chinese.Margin = new Thickness(0, 0, 0, 4);
                english.HorizontalAlignment = HorizontalAlignment.Center;
                var stack = new StackPanel { Orientation = Orientation.Vertical };
                stack.Children.Add(chinese);
                stack.Children.Add(english);
                frame.Child = stack;
            }
            else
            {
                var grid = new Grid();
                Grid.SetColumn(chinese, 0);
                Grid.SetColumn(english, 1);
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                grid.Children.Add(chinese);
                grid.Children.Add(english);
                frame.Child = grid;
            }
            return frame;
        }

        private FrameworkElement LanguageSwitchRow()
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            var label = Text("语言", 14);
            label.Margin = new Thickness(0, 0, 12, 0);
            row.Children.Add(label);
            row.Children.Add(BuildLanguageButtonsFrame(false));
            return row;
        }

        private FrameworkElement BuildLanguageSwitch()
        {
            var label = Hint("语言");
            label.Margin = new Thickness(0, 0, 0, 5);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            label.TextAlignment = TextAlignment.Center;
            var frame = BuildLanguageButtonsFrame(true);
            var stack = new StackPanel { Orientation = Orientation.Vertical, HorizontalAlignment = HorizontalAlignment.Right };
            stack.Children.Add(label);
            stack.Children.Add(frame);
            var card = Card(stack);
            card.Padding = new Thickness(8, 7, 8, 8);
            card.HorizontalAlignment = HorizontalAlignment.Right;
            card.Margin = new Thickness(0, 2, 0, 0);
            AutomationProperties.SetName(card, "语言切换");
            RefreshLanguageControls();
            return card;
        }
    }
}
