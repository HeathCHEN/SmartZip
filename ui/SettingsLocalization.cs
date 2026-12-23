using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private TextBox languageField;
        private ComboBox languageSelector;
        private bool languageRefreshing;
        private DispatcherTimer localizationTimer;

        private const string LanguageDescription = "从下拉框选择设置界面语言；切换后立即生效并保存到 SmartZip.ini，不丢失当前页面、设置和外观。";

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
                if (languageSelector != null)
                    languageSelector.SelectedIndex = Localization.Current == Localization.English ? 1 : 0;
            }
            finally
            {
                languageRefreshing = false;
            }
        }

        private FrameworkElement LanguageSelector()
        {
            languageSelector = new ComboBox {
                MinWidth = 180, VerticalAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Right
            };
            languageSelector.Items.Add("简体中文");
            languageSelector.Items.Add("English");
            languageSelector.SelectedIndex = Localization.Current == Localization.English ? 1 : 0;
            AutomationProperties.SetName(languageSelector, "界面语言");
            AutomationProperties.SetHelpText(languageSelector, LanguageDescription);
            languageSelector.SelectionChanged += (sender, args) =>
            {
                if (languageRefreshing)
                    return;
                string code = languageSelector.SelectedIndex == 1 ? Localization.English : Localization.Chinese;
                SetLanguage(code, true);
            };
            return languageSelector;
        }

        private FrameworkElement LanguageSwitchRow()
        {
            var row = new Grid { HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Center };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var label = Text("语言", 14);
            label.Margin = new Thickness(0, 0, 12, 0);
            label.VerticalAlignment = VerticalAlignment.Center;
            row.Children.Add(label);
            var selector = LanguageSelector();
            Grid.SetColumn(selector, 1);
            row.Children.Add(selector);
            return row;
        }
    }
}
