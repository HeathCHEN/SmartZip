using System;
using System.IO;
using System.Text;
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

        private void PopulateReleaseNotes(string installedVersion)
        {
            releaseNotes.Children.Clear();
            string path = Path.Combine(parentFolder, "更新说明.txt");
            if (!File.Exists(path))
                path = Path.Combine(parentFolder, "packaging", "更新说明.txt");
            if (!File.Exists(path))
            {
                releaseNotes.Children.Add(Hint("当前安装目录缺少更新说明文件。"));
                return;
            }

            string source;
            try
            {
                try { source = File.ReadAllText(path, new UTF8Encoding(false, true)); }
                catch (DecoderFallbackException) { source = File.ReadAllText(path, Encoding.Default); }
            }
            catch (Exception error)
            {
                if (!(error is IOException) && !(error is UnauthorizedAccessException))
                    throw;
                releaseNotes.Children.Add(Hint("暂时无法读取更新说明。"));
                return;
            }

            source = source.Replace("\r\n", "\n").Replace('\r', '\n');
            var matches = ReleaseHeading.Matches(source);
            if (matches.Count == 0)
            {
                releaseNotes.Children.Add(Section("更新说明", NoteLines(source)));
                return;
            }

            for (int i = 0; i < matches.Count; i++)
            {
                Match heading = matches[i];
                int start = heading.Index + heading.Length;
                int end = i + 1 < matches.Count ? matches[i + 1].Index : source.Length;
                string releaseVersion = heading.Groups["version"].Value.Trim();
                var notes = NoteLines(source.Substring(start, end - start));
                if (i == 0)
                {
                    var highlight = new StackPanel();
                    var header = new DockPanel { Margin = new Thickness(16, 15, 16, 11) };
                    var badge = new Border {
                        Width = 42, Height = 42, CornerRadius = new CornerRadius(8),
                        Background = Brush("SubtleHover"), Child = Glyph("\uE789", 20, "IconAccent"),
                        Margin = new Thickness(0, 0, 12, 0)
                    };
                    DockPanel.SetDock(badge, Dock.Left);
                    header.Children.Add(badge);
                    if (releaseVersion == installedVersion)
                    {
                        var current = new Border {
                            Background = Brush("SubtleHover"), CornerRadius = new CornerRadius(4),
                            Padding = new Thickness(8, 3, 8, 3), Margin = new Thickness(8, 0, 0, 0),
                            VerticalAlignment = VerticalAlignment.Center, Child = Hint("当前版本")
                        };
                        DockPanel.SetDock(current, Dock.Right);
                        header.Children.Add(current);
                    }
                    var name = Text("SmartZip " + releaseVersion, 20, FontWeights.SemiBold);
                    name.VerticalAlignment = VerticalAlignment.Center;
                    header.Children.Add(name);
                    highlight.Children.Add(header);
                    highlight.Children.Add(new Border {
                        BorderBrush = Brush("Line"), BorderThickness = new Thickness(0, 1, 0, 0),
                        Padding = new Thickness(16, 11, 16, 10), Child = notes
                    });
                    var feature = Card(highlight);
                    feature.Margin = new Thickness(0, 0, 0, 16);
                    releaseNotes.Children.Add(feature);
                    continue;
                }

                if (i == 1)
                {
                    var history = Text("版本历史", 16, FontWeights.SemiBold);
                    history.Margin = new Thickness(0, 0, 0, 7);
                    releaseNotes.Children.Add(history);
                }
                notes.Margin = new Thickness(13, 1, 13, 6);
                var release = new Expander {
                    Header = Text(releaseVersion, 14, FontWeights.SemiBold), Content = notes,
                    Style = (Style)Application.Current.FindResource("NavigationGroup")
                };
                AutomationProperties.SetName(release, "SmartZip " + releaseVersion);
                var card = Card(release);
                card.Margin = new Thickness(0, 0, 0, 6);
                releaseNotes.Children.Add(card);
            }
        }

        private static StackPanel NoteLines(string content)
        {
            var notes = new StackPanel();
            foreach (string line in content.Split('\n'))
            {
                string text = line.TrimStart().TrimEnd();
                if (text.Length == 0)
                    continue;
                bool bullet = text.StartsWith("- ", StringComparison.Ordinal);
                var paragraph = Text(bullet ? text.Substring(2) : text);
                var row = new DockPanel { Margin = new Thickness(Math.Min(26, (line.Length - line.TrimStart().Length) * 5), 2, 0, 5) };
                if (bullet)
                {
                    var marker = Hint("•");
                    marker.Margin = new Thickness(0, 0, 8, 0);
                    DockPanel.SetDock(marker, Dock.Left);
                    row.Children.Add(marker);
                }
                row.Children.Add(paragraph);
                notes.Children.Add(row);
            }
            return notes;
        }
    }
}
