using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private const string ConfigurationFileFilter = "SmartZip 配置文件|*.ini";
        private readonly Dictionary<string, string> savedFields = new Dictionary<string, string>();
        private readonly Dictionary<string, string[]> savedRules = new Dictionary<string, string[]>();
        private readonly Queue<string[]> actionsAfterSave = new Queue<string[]>();
        private readonly DispatcherTimer saveTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
        private SettingsChanges pendingSave;
        private bool settingsReady;
        private bool closeAfterSave;
        private bool allowClose;
        private bool configurationImportPending;

        private void ImportConfiguration()
        {
            var file = new OpenFileDialog {
                Title = Localization.T("导入 SmartZip 配置"), Filter = Localization.T(ConfigurationFileFilter), DefaultExt = ".ini"
            };
            if (file.ShowDialog(this) != true || MessageBox.Show(this,
                Localization.T("导入会替换当前配置和密码库。SmartZip 会先备份当前配置，导入后重新打开设置。"),
                Localization.T("导入配置"), MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes)
                return;

            configurationImportPending = true;
            body.IsEnabled = false;
            SendAfterSaving("import-config", file.FileName);
        }

        private void ResetAllSettings()
        {
            if (MessageBox.Show(this,
                Localization.T("重置会把整个软件的所有设置和规则恢复为默认值，但不会重置密码库（已保存的密码、密码库保护、外部密码库位置、密码/字典文件列表都会保留）。当前配置会先备份到程序目录。继续吗？"),
                Localization.T("重置设置"), MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes)
                return;
            configurationImportPending = true;
            body.IsEnabled = false;
            SendAfterSaving("reset-settings");
        }

        private void SettingsReset(string backupName)
        {
            MessageBox.Show(this,
                Localization.T("已重置全部设置，密码库已保留。原配置已备份到程序目录中的「") + backupName + Localization.T("」。"),
                Localization.T("重置设置"), MessageBoxButton.OK, MessageBoxImage.Information);
            Send("restart-settings");
        }

        private void ExportConfiguration()
        {
            var file = new SaveFileDialog {
                Title = Localization.T("导出 SmartZip 配置"), Filter = Localization.T(ConfigurationFileFilter),
                FileName = Localization.T("SmartZip-配置备份.ini"), DefaultExt = ".ini", AddExtension = true, CheckPathExists = true
            };
            if (file.ShowDialog(this) == true)
                SendAfterSaving("export-config", file.FileName);
        }

        private void ConfigurationImported(string backupName)
        {
            MessageBox.Show(this, Localization.T("配置已导入。原配置已备份到程序目录中的「") + backupName + Localization.T("」。"),
                Localization.T("导入配置"), MessageBoxButton.OK, MessageBoxImage.Information);
            Send("restart-settings");
        }

        private void CloseForConfigurationRestart()
        {
            ExitCommand = null;
            allowClose = true;
            Close();
        }

        private void RestoreAfterConfigurationImport()
        {
            configurationImportPending = false;
            body.IsEnabled = true;
        }

        private void ConfigureAutoSave()
        {
            saveTimer.Tick += (sender, args) => SaveChanges();
            foreach (var pair in fields)
            {
                var check = pair.Value as CheckBox;
                if (check != null)
                {
                    check.Checked += (sender, args) => ScheduleSave();
                    check.Unchecked += (sender, args) => ScheduleSave();
                    continue;
                }
                var combo = pair.Value as ComboBox;
                if (combo != null)
                {
                    combo.SelectionChanged += (sender, args) => ScheduleSave();
                    continue;
                }
                var input = (TextBox)pair.Value;
                string key = pair.Key;
                input.TextChanged += (sender, args) => ScheduleSave();
                var number = input as SettingsNumberBox;
                if (number != null)
                    number.LostKeyboardFocus += (sender, args) => ValidateNumber(key, number);
            }
            foreach (var rule in rules.Values)
                rule.Items.CollectionChanged += (sender, args) => ScheduleSave();

            Closing += (sender, args) =>
            {
                if (!settingsReady || allowClose)
                    return;
                args.Cancel = true;
                closeAfterSave = true;
                Dispatcher.BeginInvoke(new Action(SaveChanges));
            };
        }

        private void ScheduleSave()
        {
            if (!settingsReady)
                return;
            saveTimer.Stop();
            saveTimer.Start();
        }

        private void ValidateNumber(string key, SettingsNumberBox input)
        {
            if (!settingsReady || input.GetStoredValue() == savedFields[key] || input.HasValidValue)
                return;
            string value;
            if (pendingSave == null || !pendingSave.Fields.TryGetValue(key, out value))
                value = savedFields[key];
            input.SetStoredValue(value);
            SetStatus(string.Format("「{0}」请输入 {1} 到 {2} 之间的整数，已恢复有效值。",
                AutomationProperties.GetName(input), input.Minimum, input.Maximum));
        }

        private void SendAfterSaving(params string[] values)
        {
            if (!settingsReady)
                return;
            actionsAfterSave.Enqueue(values);
            SaveChanges();
        }

        private void SaveChanges()
        {
            saveTimer.Stop();
            if (!settingsReady || pendingSave != null)
                return;

            var changes = new SettingsChanges();
            foreach (var pair in fields)
            {
                var check = pair.Value as CheckBox;
                var number = pair.Value as SettingsNumberBox;
                var combo = pair.Value as ComboBox;
                if (number != null && !number.HasValidValue)
                    continue;
                string value;
                if (number != null)
                    value = number.GetStoredValue();
                else if (check != null)
                    value = check.IsChecked == true ? "1" : "0";
                else if (combo != null)
                    value = combo.SelectedItem as string ?? "";
                else
                {
                    var input = (TextBox)pair.Value;
                    if (pathFields.Contains(pair.Key))
                        NormalizePathInput(input);
                    value = input.Text;
                }
                if (value != savedFields[pair.Key])
                    changes.Fields.Add(pair.Key, value);
            }
            foreach (var pair in rules)
            {
                var ruleValues = pair.Value.Items.Select(entry => entry.Value);
                if (!ruleValues.SequenceEqual(savedRules[pair.Key]))
                    changes.Rules.Add(pair.Key, ruleValues.ToArray());
            }
            var watchFolders = CollectWatchFolders();
            if (!watchFolders.SequenceEqual(savedWatchFolders, StringComparer.OrdinalIgnoreCase))
                changes.Rules.Add(WatchFoldersKey, watchFolders);
            var passFiles = CollectPasswordFiles();
            if (!passFiles.SequenceEqual(savedPasswordFiles, StringComparer.OrdinalIgnoreCase))
                changes.Rules.Add(PasswordFilesKey, passFiles);

            if (changes.Fields.Count == 0 && changes.Rules.Count == 0)
            {
                while (actionsAfterSave.Count > 0)
                    Send(actionsAfterSave.Dequeue());
                if (closeAfterSave && !passwordWritePending && !configurationImportPending)
                {
                    allowClose = true;
                    Close();
                }
                return;
            }

            var values = new List<string> { "save", "apply", changes.Fields.Count.ToString(CultureInfo.InvariantCulture) };
            foreach (var field in changes.Fields)
            {
                values.Add(field.Key);
                values.Add(field.Value);
            }
            foreach (var rule in changes.Rules)
            {
                values.Add(rule.Key);
                values.Add(rule.Value.Length.ToString(CultureInfo.InvariantCulture));
                values.AddRange(rule.Value);
            }
            pendingSave = changes;
            Send(values.ToArray());
        }

        private void CompleteSave()
        {
            foreach (var field in pendingSave.Fields)
                savedFields[field.Key] = field.Value;
            foreach (var rule in pendingSave.Rules)
            {
                if (rule.Key == WatchFoldersKey)
                    savedWatchFolders = rule.Value;
                else if (rule.Key == PasswordFilesKey)
                    savedPasswordFiles = rule.Value;
                else
                    savedRules[rule.Key] = rule.Value;
            }
            pendingSave = null;
            if (status.Text.StartsWith("保存设置失败", StringComparison.Ordinal) ||
                status.Text.StartsWith(Localization.T("保存设置失败"), StringComparison.Ordinal))
                SetStatus("");
            SaveChanges();
        }

        private void SaveFailed(string error)
        {
            pendingSave = null;
            actionsAfterSave.Clear();
            if (configurationImportPending)
                RestoreAfterConfigurationImport();
            SetStatus("保存设置失败。 " + error);
            if (!closeAfterSave)
                return;
            closeAfterSave = false;
            ExitCommand = "close";
            if (MessageBox.Show(this, Localization.T("设置保存失败，是否关闭窗口？\n\n") + error, "SmartZip",
                MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) == MessageBoxResult.Yes)
            {
                allowClose = true;
                Close();
            }
        }

        private sealed class SettingsChanges
        {
            internal readonly Dictionary<string, string> Fields = new Dictionary<string, string>();
            internal readonly Dictionary<string, string[]> Rules = new Dictionary<string, string[]>();
        }
    }
}
