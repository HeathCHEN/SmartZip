using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private readonly Dictionary<string, string> savedFields = new Dictionary<string, string>();
        private readonly Dictionary<string, string[]> savedRules = new Dictionary<string, string[]>();
        private readonly Queue<string[]> actionsAfterSave = new Queue<string[]>();
        private readonly DispatcherTimer saveTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
        private SettingsChanges pendingSave;
        private bool settingsReady;
        private bool closeAfterSave;
        private bool allowClose;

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
                var input = (TextBox)pair.Value;
                string key = pair.Key;
                input.TextChanged += (sender, args) => ScheduleSave();
                if (input.Tag is int)
                    input.LostKeyboardFocus += (sender, args) => ValidateNumber(key, input);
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

        private static bool IsValidNumber(string key, TextBox input)
        {
            int number;
            return int.TryParse(input.Text, out number) && number >= (key == "logMax" ? 1 : 0) && number <= (int)input.Tag;
        }

        private void ValidateNumber(string key, TextBox input)
        {
            if (!settingsReady || input.Text == savedFields[key] || IsValidNumber(key, input))
                return;
            string value;
            if (pendingSave == null || !pendingSave.Fields.TryGetValue(key, out value))
                value = savedFields[key];
            input.Text = value;
            SetStatus(string.Format("「{0}」请输入 {1} 到 {2} 之间的整数，已恢复有效值。",
                AutomationProperties.GetName(input), key == "logMax" ? 1 : 0, input.Tag));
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
                var input = pair.Value as TextBox;
                string value = check != null ? (check.IsChecked == true ? "1" : "0") : input.Text;
                if (value != savedFields[pair.Key] && (input == null || !(input.Tag is int) || IsValidNumber(pair.Key, input)))
                    changes.Fields.Add(pair.Key, value);
            }
            foreach (var pair in rules)
            {
                var ruleValues = pair.Value.Items.Select(entry => entry.Value);
                if (!ruleValues.SequenceEqual(savedRules[pair.Key]))
                    changes.Rules.Add(pair.Key, ruleValues.ToArray());
            }

            if (changes.Fields.Count == 0 && changes.Rules.Count == 0)
            {
                while (actionsAfterSave.Count > 0)
                    Send(actionsAfterSave.Dequeue());
                if (closeAfterSave && !passwordWritePending)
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
                savedRules[rule.Key] = rule.Value;
            pendingSave = null;
            if (status.Text.StartsWith("保存设置失败", StringComparison.Ordinal))
                SetStatus("");
            SaveChanges();
        }

        private void SaveFailed(string error)
        {
            pendingSave = null;
            actionsAfterSave.Clear();
            SetStatus("保存设置失败。 " + error);
            if (!closeAfterSave)
                return;
            closeAfterSave = false;
            ExitCommand = "close";
            if (MessageBox.Show(this, "设置保存失败，是否关闭窗口？\n\n" + error, "SmartZip",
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
