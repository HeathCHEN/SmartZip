using System;
using System.Collections.ObjectModel;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private const string RuleSeparator = "<--->";
        private const int RulePreviewCount = 3;

        private FrameworkElement RuleList(string key, string title, string description, bool mapping = false,
            bool collapseLongList = false)
        {
            var group = new RuleField(title, mapping);
            rules.Add(key, group);
            var add = Button("新增", () => EditRule(group, null));
            add.VerticalAlignment = VerticalAlignment.Center;
            AutomationProperties.SetName(add, "新增" + title);
            DockPanel.SetDock(add, Dock.Right);

            var label = SettingTitle(title, description);
            label.Tag = "section";
            AutomationProperties.SetHelpText(label, description);
            AutomationProperties.SetName(label, title);
            var heading = new StackPanel();
            heading.Children.Add(label);
            heading.Children.Add(SettingDescription(description));

            var toolbar = new DockPanel { Margin = new Thickness(13, 9, 13, 9) };
            toolbar.Children.Add(add);
            toolbar.Children.Add(heading);

            var list = new ItemsControl {
                ItemsSource = group.Items,
                ItemTemplate = (DataTemplate)Application.Current.FindResource("RuleEntryRow")
            };
            if (collapseLongList)
            {
                bool expanded = false;
                var toggle = new Button { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 0, 0) };
                DockPanel.SetDock(toggle, Dock.Right);
                toolbar.Children.Insert(1, toggle);

                Action refresh = () =>
                {
                    int hiddenCount = group.Items.Count - RulePreviewCount;
                    toggle.Visibility = hiddenCount > 0 ? Visibility.Visible : Visibility.Collapsed;
                    string caption = expanded ? "收起" : string.Format("展开剩余 {0} 条", hiddenCount);
                    toggle.Content = caption;
                    AutomationProperties.SetName(toggle, caption + "，" + title);
                    if (!expanded && hiddenCount > 0)
                        list.ItemsSource = group.Items.Take(RulePreviewCount).ToArray();
                    else
                        list.ItemsSource = group.Items;
                };
                toggle.Click += (sender, args) =>
                {
                    expanded = !expanded;
                    refresh();
                };
                group.Items.CollectionChanged += (sender, args) => refresh();
                refresh();
            }
            list.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler((sender, args) =>
            {
                var button = args.OriginalSource as Button;
                var entry = button == null ? null : button.DataContext as RuleEntry;
                if (entry == null)
                    return;
                if (Equals(button.Tag, "delete"))
                    group.Items.Remove(entry);
                else if (Equals(button.Tag, "edit"))
                    EditRule(group, entry);
                args.Handled = true;
            }));

            var empty = Hint("暂无规则");
            empty.Margin = new Thickness(13, 8, 13, 8);
            group.Items.CollectionChanged += (sender, args) => empty.Visibility =
                group.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            var content = new StackPanel();
            content.Children.Add(toolbar);
            content.Children.Add(list);
            content.Children.Add(empty);
            var card = Card(content);
            card.Margin = new Thickness(0, 0, 0, 6);
            return card;
        }

        private static FrameworkElement RuleSection(string title, params FrameworkElement[] cards)
        {
            var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 8) };
            var heading = Text(title, 16, FontWeights.Medium);
            heading.Margin = new Thickness(0, 0, 0, 7);
            heading.Tag = "section";
            AutomationProperties.SetName(heading, title);
            stack.Children.Add(heading);
            foreach (var card in cards)
                stack.Children.Add(card);
            return stack;
        }

        private void EditRule(RuleField group, RuleEntry entry)
        {
            bool adding = entry == null;
            bool mapping = group.Mapping && (adding || entry.HasMapping);
            var editor = new StackPanel();
            var first = EntryField(editor, mapping ? "查找内容" : "规则内容",
                adding ? "" : mapping ? entry.Find : entry.Value);
            TextBox replacement = null;
            if (mapping)
            {
                replacement = EntryField(editor, "替换内容", adding ? "" : entry.Replacement);
                var hint = Hint("留空会移除匹配内容。");
                hint.Margin = new Thickness(0, 6, 0, 0);
                editor.Children.Add(hint);
            }
            else if (group.Mapping)
            {
                var hint = Hint("原始规则使用 <---> 分隔查找内容和替换内容。");
                hint.Margin = new Thickness(0, 6, 0, 0);
                editor.Children.Add(hint);
            }

            string value = "";
            if (!ShowEntryEditor((adding ? "新增" : "修改") + group.Title, editor, first, () =>
            {
                if (first.Text.Length == 0)
                    return mapping ? "请输入查找内容。" : "请输入规则内容。";
                if (mapping && (first.Text.Contains(RuleSeparator) || replacement.Text.Contains(RuleSeparator)))
                    return "查找内容和替换内容不能包含规则分隔符 <--->。";
                value = mapping ? first.Text + RuleSeparator + replacement.Text : first.Text;
                if (value.IndexOfAny(new[] { '\r', '\n', '\0' }) >= 0)
                    return "请输入一行规则。";
                if ((entry == null || value != entry.Value) && group.Items.Any(row => row != entry && row.Value == value))
                    return "这条规则已经存在。";
                return null;
            }))
                return;

            if (adding)
                group.Append(value);
            else if (value != entry.Value)
                group.Items[group.Items.IndexOf(entry)] = new RuleEntry(value, group.Mapping);
        }

        private sealed class RuleField
        {
            internal readonly string Title;
            internal readonly bool Mapping;
            internal readonly ObservableCollection<RuleEntry> Items = new ObservableCollection<RuleEntry>();

            internal RuleField(string title, bool mapping)
            {
                Title = title;
                Mapping = mapping;
            }

            internal void Append(string value)
            {
                Items.Add(new RuleEntry(value, Mapping));
            }
        }

        private sealed class RuleEntry
        {
            public string Value { get; private set; }
            public string Find { get; private set; }
            public string Replacement { get; private set; }
            public string ReplacementLabel { get { return Replacement.Length == 0 ? "移除匹配内容" : Replacement; } }
            public string EditLabel { get { return "修改规则 " + Value; } }
            public string DeleteLabel { get { return "删除规则 " + Value; } }
            public bool HasMapping { get; private set; }

            internal RuleEntry(string value, bool mapping)
            {
                Value = value;
                int divider = mapping ? value.IndexOf(RuleSeparator, StringComparison.Ordinal) : -1;
                HasMapping = divider > 0 && value.IndexOf(RuleSeparator, divider + RuleSeparator.Length, StringComparison.Ordinal) < 0;
                Find = HasMapping ? value.Substring(0, divider) : value;
                Replacement = HasMapping ? value.Substring(divider + RuleSeparator.Length) : "";
            }
        }
    }
}
