using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private const int PasswordPreviewCount = 3;
        private const double PasswordPageMinimumContentHeight = 450;
        private List<PasswordEntry> passwordEntries = new List<PasswordEntry>();
        private readonly ListBox passwordList = new ListBox();
        private readonly TextBlock passwordCount = Hint("");
        private readonly TextBlock emptyPasswordList = Hint("还没有保存的密码");
        private Button passwordListToggle;
        private FrameworkElement passwordPage;
        private Border passwordListCard;
        private bool passwordListExpanded;
        private bool passwordWritePending;

        private ScrollViewer PasswordScroll
        {
            get { return passwordList.Template == null ? null : passwordList.Template.FindName("PasswordScroll", passwordList) as ScrollViewer; }
        }

        private FrameworkElement BuildPasswordLibrary()
        {
            var add = Button("新增密码", () => EditPassword(null));
            add.Style = (Style)Application.Current.FindResource("PrimaryButton");
            var import = Button("导入密码", ImportPasswords, "支持文本文件和旧版 SmartZip.ini。");
            var commands = new StackPanel { Orientation = Orientation.Horizontal };
            commands.Children.Add(add);
            commands.Children.Add(import);

            var title = Text("密码列表", 16, FontWeights.SemiBold);
            title.Tag = "section";
            AutomationProperties.SetName(title, title.Text);
            var heading = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            heading.Children.Add(title);
            heading.Children.Add(passwordCount);

            var toolbar = new DockPanel { Margin = new Thickness(13, 9, 13, 9) };
            DockPanel.SetDock(commands, Dock.Right);
            toolbar.Children.Add(commands);
            toolbar.Children.Add(heading);

            passwordList.Style = (Style)Application.Current.FindResource("PasswordList");
            AutomationProperties.SetName(passwordList, "已保存的密码");
            passwordList.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(PasswordRowAction));
            emptyPasswordList.Margin = new Thickness(13, 14, 13, 14);
            var listBody = new Grid();
            listBody.Children.Add(passwordList);
            listBody.Children.Add(emptyPasswordList);

            passwordListToggle = Button("展开全部", () =>
            {
                passwordListExpanded = !passwordListExpanded;
                UpdatePasswordPreview();
                var scroll = PasswordScroll;
                if (scroll != null)
                    scroll.ScrollToTop();
            });
            passwordListToggle.Margin = new Thickness(0);
            passwordListToggle.HorizontalAlignment = HorizontalAlignment.Center;
            var footer = new Border {
                BorderBrush = Brush("Line"), BorderThickness = new Thickness(0, 1, 0, 0),
                Padding = new Thickness(13, 5, 13, 5), Child = passwordListToggle
            };
            footer.SetBinding(VisibilityProperty, new Binding("Visibility") { Source = passwordListToggle });

            var listPanel = new DockPanel();
            DockPanel.SetDock(toolbar, Dock.Top);
            listPanel.Children.Add(toolbar);
            DockPanel.SetDock(footer, Dock.Bottom);
            listPanel.Children.Add(footer);
            listPanel.Children.Add(new Border {
                BorderBrush = Brush("Line"), BorderThickness = new Thickness(0, 1, 0, 0), Child = listBody
            });
            passwordListCard = Card(listPanel);
            passwordListCard.VerticalAlignment = VerticalAlignment.Top;

            var options = Section("密码管理设置",
                Check("autoAddPass", "自动添加已用密码"),
                Check("dynamicPassSort", "按使用次数排序"),
                Number("autoRemovePass", "保留常用密码数", 3600, "0 表示关闭。需要开启自动添加或动态排序。"));

            var page = new DockPanel { MaxHeight = PasswordPageMinimumContentHeight };
            DockPanel.SetDock(options, Dock.Top);
            page.Children.Add(options);
            page.Children.Add(passwordListCard);

            var pageScroll = new ScrollViewer {
                Content = page, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
            };
            // Keep the list virtualized while leaving room for the preview in short windows.
            pageScroll.ScrollChanged += (sender, args) =>
            {
                if (args.OriginalSource == pageScroll && args.ViewportHeightChange != 0)
                    page.MaxHeight = Math.Max(args.ViewportHeight, PasswordPageMinimumContentHeight);
            };
            passwordList.PreviewMouseWheel += (sender, args) =>
            {
                if (pageScroll.ScrollableHeight == 0)
                    return;
                var scroll = PasswordScroll;
                if (scroll != null && (args.Delta > 0 ? scroll.VerticalOffset > 0 : scroll.VerticalOffset < scroll.ScrollableHeight))
                    return;
                args.Handled = true;
                pageScroll.RaiseEvent(new MouseWheelEventArgs(args.MouseDevice, args.Timestamp, args.Delta) {
                    RoutedEvent = Mouse.MouseWheelEvent
                });
            };
            UpdatePasswordPreview();
            return pageScroll;
        }

        private void LoadPasswordList(string[] data)
        {
            var entries = new List<PasswordEntry>();
            for (int i = 2; i < data.Length; i += 2)
                entries.Add(new PasswordEntry(data[i], data[i + 1]));

            var scroll = passwordList.IsLoaded ? PasswordScroll : null;
            double offset = scroll == null ? 0 : scroll.VerticalOffset;
            passwordEntries = entries;
            passwordCount.Text = string.Format("{0} 条密码", entries.Count);
            emptyPasswordList.Visibility = entries.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            UpdatePasswordPreview();
            if (passwordListExpanded && scroll != null && offset > 0)
                Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(() => scroll.ScrollToVerticalOffset(offset)));
        }

        private void UpdatePasswordPreview()
        {
            bool hasMore = passwordEntries.Count > PasswordPreviewCount;
            if (!hasMore)
                passwordListExpanded = false;
            passwordList.ItemsSource = !hasMore || passwordListExpanded
                ? passwordEntries : passwordEntries.Take(PasswordPreviewCount).ToList();
            passwordListToggle.Visibility = hasMore ? Visibility.Visible : Visibility.Collapsed;
            passwordListToggle.Content = passwordListExpanded ? "收起" : "展开全部";
        }

        private void PasswordRowAction(object sender, RoutedEventArgs args)
        {
            var button = args.OriginalSource as Button;
            var entry = button == null ? null : button.DataContext as PasswordEntry;
            if (entry == null || passwordWritePending)
                return;
            if (Equals(button.Tag, "delete"))
                StartPasswordWrite("password-change", "delete", entry.Value);
            else if (Equals(button.Tag, "edit"))
                EditPassword(entry);
            args.Handled = true;
        }

        private void EditPassword(PasswordEntry entry)
        {
            bool adding = entry == null;
            if (adding && passwordEntries.Count >= 2000)
            {
                MessageBox.Show(this, "密码库已达到 2000 条。请先删除一条再新增。", "密码库",
                    MessageBoxButton.OK, MessageBoxImage.Information);
                return;
            }

            var content = new StackPanel();
            var input = EntryField(content, "密码", adding ? "" : entry.Value);
            if (!ShowEntryEditor(adding ? "新增密码" : "修改密码", content, input, () =>
            {
                string value = input.Text;
                if (string.IsNullOrWhiteSpace(value) || value.Length > 256 || value.IndexOfAny(new[] { '\r', '\n' }) >= 0)
                    return "请输入一行密码，长度为 1 到 256 个字符。";
                if ((entry == null || entry.Value != value) &&
                    passwordEntries.Any(row => row != entry && row.Value == value))
                    return "密码库里已经有这条密码。";
                return null;
            }))
                return;
            if (adding)
                StartPasswordWrite("password-change", "add", input.Text);
            else if (input.Text != entry.Value)
                StartPasswordWrite("password-change", "replace", entry.Value, input.Text);
        }

        private void ImportPasswords()
        {
            var file = new OpenFileDialog { Title = "选择要导入的密码文件", Filter = "密码列表或旧版配置|*.txt;*.ini" };
            if (file.ShowDialog(this) == true)
                StartPasswordWrite("import", file.FileName);
        }

        private void StartPasswordWrite(params string[] values)
        {
            passwordWritePending = true;
            passwordListCard.IsEnabled = false;
            Send(values);
        }

        private void CompletePasswordWrite()
        {
            passwordWritePending = false;
            passwordListCard.IsEnabled = true;
            SaveChanges();
        }

        private sealed class PasswordEntry
        {
            public string Value { get; private set; }
            public string Uses { get; private set; }

            internal PasswordEntry(string value, string uses)
            {
                Value = value;
                Uses = "使用 " + uses + " 次";
            }
        }
    }
}
