using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private readonly StackPanel releaseNotes = new StackPanel();
        private static readonly Regex ReleaseHeading = new Regex(
            @"(?m)^={3,}[ \t]*\nSmartZip[ \t]+(?<version>\d[^\n]*)\n={3,}[ \t]*(?:\n|$)");
        private static readonly Regex VersionKey = new Regex(@"^\d+(?:\.\d+)?");
        private static readonly Regex CategoryHeading = new Regex(@"^(?:【(?<category>[^】]+)】|\[(?<categoryEn>New|Fixes|Changes|Other)\])$");
        private static readonly string[] NoteCategories = { "新增", "修复", "调整", "其他" };
        private static readonly Dictionary<string, string> NoteTags = new Dictionary<string, string> {
            { "新增", "新增" }, { "修复", "修复" }, { "优化", "调整" }, { "调整", "调整" }, { "其他", "其他" },
            { "New", "新增" }, { "Fixes", "修复" }, { "Changes", "调整" }, { "Other", "其他" }
        };
        private static readonly string[] FixLeads = { "修复", "修正", "解决", "纠正", "修好", "避免", "防止" };
        private static readonly string[] FeatureLeads = {
            "新增", "增加", "加入", "添加", "支持", "允许", "提供", "补齐", "补充", "扩展", "兼容", "适配", "引入", "现在"
        };
        private static readonly string[] AdjustLeads = {
            "调整", "优化", "改进", "改善", "改为", "改用", "替换", "更换", "统一", "改名", "重命名", "移除", "删除",
            "升级", "更新", "重构", "简化", "完善", "整理", "明确", "拆分", "合并"
        };

        private sealed class ReleaseNote
        {
            internal string Text;
            internal int Indent;
            internal bool Bullet;
            internal string Category;
        }

        private sealed class ReleaseGroup
        {
            internal string Version;
            internal readonly List<ReleaseNote> Notes = new List<ReleaseNote>();
        }

        private void PopulateReleaseNotes(string installedVersion)
        {
            releaseNotes.Children.Clear();
            string source;
            string resourceName = Localization.IsEnglish ? "ReleaseNotes.en.txt" : "ReleaseNotes.txt";
            using (var stream = typeof(SettingsWindow).Assembly.GetManifestResourceStream(resourceName)
                ?? typeof(SettingsWindow).Assembly.GetManifestResourceStream("ReleaseNotes.txt"))
            {
                if (stream == null)
                {
                    releaseNotes.Children.Add(Hint("暂时无法读取更新说明。"));
                    return;
                }
                using (var reader = new StreamReader(stream))
                    source = reader.ReadToEnd();
            }

            source = source.Replace("\r\n", "\n").Replace('\r', '\n');
            var matches = ReleaseHeading.Matches(source);
            if (matches.Count == 0)
            {
                releaseNotes.Children.Add(Section("更新说明", NoteLines(source)));
                return;
            }

            var groups = new List<ReleaseGroup>();
            for (int i = 0; i < matches.Count; i++)
            {
                Match heading = matches[i];
                int start = heading.Index + heading.Length;
                int end = i + 1 < matches.Count ? matches[i + 1].Index : source.Length;
                string version = heading.Groups["version"].Value.Trim();
                string series = GroupVersion(version);
                ReleaseGroup group = groups.Count > 0 && groups[groups.Count - 1].Version == series
                    ? groups[groups.Count - 1] : null;
                if (group == null)
                {
                    group = new ReleaseGroup { Version = series };
                    groups.Add(group);
                }
                group.Notes.AddRange(ParseNotes(source.Substring(start, end - start)));
            }
            if (groups.Count == 0)
            {
                releaseNotes.Children.Add(Hint("暂时无法读取更新说明。"));
                return;
            }

            string installedSeries = GroupVersion(installedVersion);
            for (int i = 0; i < groups.Count; i++)
            {
                ReleaseGroup group = groups[i];
                if (i == 0)
                {
                    var highlight = new StackPanel();
                    var header = new DockPanel { Margin = new Thickness(16, 15, 16, 11) };
                    var badge = new Border {
                        Width = 42, Height = 42, CornerRadius = new CornerRadius(8),
                        Child = Glyph("\uE789", 20, "IconAccent"),
                        Margin = new Thickness(0, 0, 12, 0)
                    };
                    badge.SetResourceReference(Border.BackgroundProperty, "SubtleHover");
                    DockPanel.SetDock(badge, Dock.Left);
                    header.Children.Add(badge);
                    if (!string.IsNullOrEmpty(installedSeries) && installedSeries == group.Version)
                    {
                        var current = new Border {
                            CornerRadius = new CornerRadius(4),
                            Padding = new Thickness(8, 3, 8, 3), Margin = new Thickness(8, 0, 0, 0),
                            VerticalAlignment = VerticalAlignment.Center, Child = Hint("当前版本")
                        };
                        current.SetResourceReference(Border.BackgroundProperty, "SubtleHover");
                        DockPanel.SetDock(current, Dock.Right);
                        header.Children.Add(current);
                    }
                    var name = Text("SmartZip " + group.Version, 20, FontWeights.SemiBold);
                    name.VerticalAlignment = VerticalAlignment.Center;
                    header.Children.Add(name);
                    highlight.Children.Add(header);
                    var notes = new Border {
                        BorderThickness = new Thickness(0, 1, 0, 0),
                        Padding = new Thickness(16, 11, 16, 10), Child = CategorizedNotes(group.Notes)
                    };
                    notes.SetResourceReference(Border.BorderBrushProperty, "Line");
                    highlight.Children.Add(notes);
                    var feature = Card(highlight);
                    feature.Margin = new Thickness(0, 0, 0, 16);
                    releaseNotes.Children.Add(feature);
                    continue;
                }

                if (i == 1)
                {
                    var history = Text("版本历史", 16, FontWeights.Medium);
                    history.Margin = new Thickness(0, 0, 0, 7);
                    releaseNotes.Children.Add(history);
                }
                var content = CategorizedNotes(group.Notes);
                content.Margin = new Thickness(13, 1, 13, 6);
                var release = new Expander {
                    Header = Text(group.Version, 14, FontWeights.SemiBold), Content = content,
                    Style = (Style)Application.Current.FindResource("NavigationGroup")
                };
                AutomationProperties.SetName(release, "SmartZip " + group.Version);
                var card = Card(release);
                card.Margin = new Thickness(0, 0, 0, 6);
                releaseNotes.Children.Add(card);
            }
        }

        // 4.10.1、4.10.2 这类补丁版本归并到 4.10，发布 4.11 时历史版本单独列一条。
        private static string GroupVersion(string version)
        {
            if (string.IsNullOrEmpty(version))
                return "";
            Match match = VersionKey.Match(version.Trim());
            return match.Success ? match.Value : version.Trim();
        }

        private static List<ReleaseNote> ParseNotes(string content)
        {
            var notes = new List<ReleaseNote>();
            string category = null;
            foreach (string line in content.Split('\n'))
            {
                string trimmed = line.Trim();
                if (trimmed.Length == 0)
                    continue;
                Match heading = CategoryHeading.Match(trimmed);
                if (heading.Success)
                {
                    category = CanonicalCategory(heading.Groups["category"].Success
                        ? heading.Groups["category"].Value
                        : heading.Groups["categoryEn"].Value);
                    continue;
                }
                bool bullet = trimmed.StartsWith("- ", StringComparison.Ordinal);
                string text = bullet ? trimmed.Substring(2).Trim() : trimmed;
                string noteCategory = category;
                if (bullet)
                {
                    string tagged;
                    string taggedCategory;
                    if (TagCategory(text, out tagged, out taggedCategory))
                    {
                        text = tagged;
                        if (noteCategory == null)
                            noteCategory = taggedCategory;
                    }
                    else if (noteCategory == null)
                    {
                        noteCategory = GuessCategory(text);
                    }
                }
                notes.Add(new ReleaseNote {
                    Text = text, Indent = line.Length - line.TrimStart().Length,
                    Bullet = bullet, Category = noteCategory ?? "其他"
                });
            }
            return notes;
        }

        private static string CanonicalCategory(string value)
        {
            switch (value)
            {
                case "New": return "新增";
                case "Fixes": return "修复";
                case "Changes": return "调整";
                case "Other": return "其他";
            }
            if (value.Contains("新增")) return "新增";
            if (value.Contains("修复")) return "修复";
            if (value.Contains("调整")) return "调整";
            return "其他";
        }

        private static bool TagCategory(string text, out string body, out string category)
        {
            body = text;
            category = null;
            foreach (var tag in NoteTags)
            {
                string prefix = tag.Key + "：";
                if (!text.StartsWith(prefix, StringComparison.Ordinal) && !text.StartsWith(tag.Key + ":", StringComparison.Ordinal))
                    continue;
                string matchedPrefix = text.StartsWith(prefix, StringComparison.Ordinal) ? prefix : tag.Key + ":";
                body = text.Substring(matchedPrefix.Length).TrimStart();
                category = tag.Value;
                return true;
            }
            return false;
        }

        private static string GuessCategory(string text)
        {
            string head = text.TrimStart();
            if (StartsWithAny(head, FixLeads))
                return "修复";
            if (StartsWithAny(head, FeatureLeads))
                return "新增";
            if (StartsWithAny(head, AdjustLeads))
                return "调整";
            if (head.IndexOf("修复", StringComparison.Ordinal) >= 0)
                return "修复";
            if (head.IndexOf("新增", StringComparison.Ordinal) >= 0)
                return "新增";
            return "其他";
        }

        private static bool StartsWithAny(string text, string[] prefixes)
        {
            foreach (string prefix in prefixes)
                if (text.StartsWith(prefix, StringComparison.Ordinal))
                    return true;
            return false;
        }

        private static StackPanel CategorizedNotes(List<ReleaseNote> notes)
        {
            var panel = new StackPanel();
            foreach (string category in NoteCategories)
            {
                var items = notes.FindAll(note => note.Category == category);
                if (items.Count == 0)
                    continue;
                var heading = Text(category, 13, FontWeights.SemiBold);
                heading.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                heading.Margin = new Thickness(0, panel.Children.Count == 0 ? 0 : 12, 0, 3);
                panel.Children.Add(heading);
                foreach (var note in items)
                    panel.Children.Add(NoteRow(note));
            }
            return panel;
        }

        private static StackPanel NoteLines(string content)
        {
            var notes = new StackPanel();
            foreach (var note in ParseNotes(content))
                notes.Children.Add(NoteRow(note));
            return notes;
        }

        private static FrameworkElement NoteRow(ReleaseNote note)
        {
            var paragraph = Text(note.Text);
            var row = new DockPanel { Margin = new Thickness(Math.Min(26, note.Indent * 5), 2, 0, 5) };
            if (note.Bullet)
            {
                var marker = Hint("•");
                marker.Margin = new Thickness(0, 0, 8, 0);
                DockPanel.SetDock(marker, Dock.Left);
                row.Children.Add(marker);
            }
            row.Children.Add(paragraph);
            return row;
        }
    }
}
