using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Forms = System.Windows.Forms;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private const string WatchFoldersKey = "watchDirs";
        private const string WatchFolderLabel = "要监视的文件夹";
        private readonly StackPanel watchFolderRows = new StackPanel();
        private readonly List<WatchFolderRow> watchFolderEntries = new List<WatchFolderRow>();
        private string[] savedWatchFolders = new string[0];

        private sealed class WatchFolderRow
        {
            internal TextBox Input;
            internal FrameworkElement View;
        }

        /// <summary>
        /// Multi-folder watch list styled after the single path row: the label stays in the left
        /// column, each folder has the same full-width input, path status marker and a delete
        /// button, and the picker/add buttons live under the list. Path checks use the shared
        /// PathStatus infrastructure, including the existing UNC timeout rules.
        /// </summary>
        private FrameworkElement WatchFoldersField(string description)
        {
            var layout = new Grid();
            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.35, GridUnitType.Star), MaxWidth = 264 });
            layout.ColumnDefinitions.Add(new ColumnDefinition());
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            var title = SettingTitle(WatchFolderLabel, description);
            title.Tag = "section";
            AutomationProperties.SetName(title, WatchFolderLabel);
            AutomationProperties.SetHelpText(title, description);
            title.Margin = new Thickness(0, 6, 13, 0);
            title.VerticalAlignment = VerticalAlignment.Top;
            layout.Children.Add(title);

            var right = new StackPanel();
            right.Children.Add(watchFolderRows);
            var actions = new StackPanel { Orientation = Orientation.Horizontal };
            var pick = Button("选择文件夹", AddWatchFolderFromPicker, "选择一个文件夹并添加到监视列表。");
            pick.Margin = new Thickness(0, 0, 6, 0);
            AutomationProperties.SetName(pick, WatchFolderLabel + " · 选择文件夹");
            var add = Button("添加", AddEmptyWatchFolder, "添加一条空路径，可手动输入或粘贴文件夹路径。");
            add.Margin = new Thickness(0);
            AutomationProperties.SetName(add, WatchFolderLabel + " · 添加");
            actions.Children.Add(pick);
            actions.Children.Add(add);
            right.Children.Add(actions);
            Grid.SetColumn(right, 1);
            layout.Children.Add(right);

            var hint = SettingDescription(description);
            hint.Margin = new Thickness(0, 2, 0, 0);
            Grid.SetRow(hint, 1);
            Grid.SetColumnSpan(hint, 2);
            layout.Children.Add(hint);

            // Keep one editable row available immediately for manual input.
            AddWatchFolderRow("");
            return layout;
        }

        private WatchFolderRow AddWatchFolderRow(string value)
        {
            var input = new TextBox { Text = NormalizePathText(value ?? "") };
            AutomationProperties.SetName(input, WatchFolderLabel);
            var row = new WatchFolderRow { Input = input };
            var view = new DockPanel { Margin = new Thickness(0, 0, 0, 6) };
            var remove = Button("删除", () => RemoveWatchFolderRow(row), "从监视列表移除这个文件夹。");
            remove.Margin = new Thickness(6, 0, 0, 0);
            AutomationProperties.SetName(remove, "删除监视文件夹");
            DockPanel.SetDock(remove, Dock.Right);
            view.Children.Add(remove);
            var status = PathStatus(WatchFoldersKey, WatchFolderLabel, input);
            DockPanel.SetDock(status, Dock.Right);
            view.Children.Add(status);
            view.Children.Add(input);
            row.View = view;
            watchFolderEntries.Add(row);
            watchFolderRows.Children.Add(view);
            input.TextChanged += (sender, args) => ScheduleSave();
            return row;
        }

        private void RemoveWatchFolderRow(WatchFolderRow row)
        {
            if (!watchFolderEntries.Contains(row))
                return;
            foreach (var state in pathChecks.FindAll(state => state.Input == row.Input))
                state.Timer.Stop();
            pathChecks.RemoveAll(state => state.Input == row.Input);
            watchFolderEntries.Remove(row);
            watchFolderRows.Children.Remove(row.View);
            if (watchFolderEntries.Count == 0)
                AddWatchFolderRow("");
            ScheduleSave();
        }

        private void AddEmptyWatchFolder()
        {
            var row = AddWatchFolderRow("");
            Dispatcher.BeginInvoke(new Action(() => row.Input.Focus()));
            ScheduleSave();
        }

        private void AddWatchFolderFromPicker()
        {
            using (var dialog = new Forms.FolderBrowserDialog { Description = Localization.T("选择要监视的文件夹") })
            {
                string current = "";
                var last = watchFolderEntries.LastOrDefault(row => NormalizePathText(row.Input.Text).Length > 0);
                if (last != null)
                {
                    current = Environment.ExpandEnvironmentVariables(
                        NormalizePathText(last.Input.Text).Replace("%SmartZipDir%", parentFolder ?? ""));
                }
                if (current.Length > 0 && Directory.Exists(current))
                    dialog.SelectedPath = current;
                if (dialog.ShowDialog(new DialogOwner(this)) != Forms.DialogResult.OK)
                    return;
                string path = NormalizePathText(dialog.SelectedPath);
                if (path.Length == 0)
                    return;
                WatchFolderRow duplicate = FindWatchFolderRow(path);
                if (duplicate != null)
                {
                    duplicate.Input.Focus();
                    duplicate.Input.SelectAll();
                    return;
                }
                WatchFolderRow empty = watchFolderEntries.FirstOrDefault(row => NormalizePathText(row.Input.Text).Length == 0);
                if (empty != null)
                {
                    empty.Input.Text = path;
                    empty.Input.Focus();
                    empty.Input.CaretIndex = empty.Input.Text.Length;
                }
                else
                {
                    var added = AddWatchFolderRow(path);
                    added.Input.Focus();
                }
            }
            ScheduleSave();
        }

        private WatchFolderRow FindWatchFolderRow(string value)
        {
            string key = WatchFolderKey(value);
            if (key.Length == 0)
                return null;
            return watchFolderEntries.FirstOrDefault(row => WatchFolderKey(row.Input.Text) == key);
        }

        private void ClearWatchFolderRows()
        {
            foreach (var row in watchFolderEntries)
            {
                foreach (var state in pathChecks.FindAll(state => state.Input == row.Input))
                    state.Timer.Stop();
                pathChecks.RemoveAll(state => state.Input == row.Input);
            }
            watchFolderEntries.Clear();
            watchFolderRows.Children.Clear();
        }

        private void LoadWatchFolders(string[] data)
        {
            ClearWatchFolderRows();
            var saved = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 2; i < data.Length; i += 2)
            {
                string value = NormalizePathText(data[i] ?? "");
                if (value.Length == 0)
                    continue;
                if (!seen.Add(WatchFolderKey(value)))
                    continue;
                saved.Add(value);
                AddWatchFolderRow(value);
            }
            AddWatchFolderRow("");
            savedWatchFolders = saved.ToArray();
        }

        private string[] CollectWatchFolders()
        {
            var values = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var row in watchFolderEntries)
            {
                NormalizePathInput(row.Input);
                string value = NormalizePathText(row.Input.Text);
                if (value.Length == 0)
                    continue;
                if (!seen.Add(WatchFolderKey(value)))
                    continue;
                values.Add(value);
            }
            return values.ToArray();
        }

        private static string WatchFolderKey(string raw)
        {
            string text = NormalizePathText(raw);
            if (text.Length == 0)
                return "";
            string trimmed = text.TrimEnd('\\', '/');
            if (trimmed.Length == 2 && trimmed[1] == ':')
                return trimmed + "\\";
            return trimmed.Length == 0 ? text : trimmed;
        }
    }
}
