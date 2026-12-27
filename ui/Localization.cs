using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    /// <summary>
    /// 中英双语资源与运行时界面翻译。
    /// 资源源文件为 ui/LocalizationStrings.tsv（中文原文 -> English，按行 TAB 分隔，\n/\t 转义），
    /// 默认简体中文；英文模式下对 WPF 逻辑/视觉树中的文字属性按原文查表翻译，
    /// 切回中文时恢复原文，不重建页面、不丢失当前页面/设置/主题。
    /// </summary>
    internal static class Localization
    {
        internal const string Chinese = "zh-CN";
        internal const string English = "en";

        private static readonly Dictionary<string, string> EnglishText = LoadStrings();
        private static readonly List<PatternRule> Patterns = BuildPatterns();

        private static string currentLanguage = Chinese;
        internal static string Current { get { return currentLanguage; } }
        internal static bool IsEnglish { get { return currentLanguage == English; } }

        internal static string Normalize(string value)
        {
            string text = (value ?? "").Trim().ToLowerInvariant();
            if (text == "en" || text == "en-us" || text == "en-gb" || text == "english")
                return English;
            return Chinese;
        }

        internal static string T(string text)
        {
            return Translate(text, Current);
        }

        internal static string T(string text, string language)
        {
            return Translate(text, language);
        }

        internal static void SetCurrent(string language)
        {
            currentLanguage = Normalize(language);
        }

        private static Dictionary<string, string> LoadStrings()
        {
            var map = new Dictionary<string, string>(StringComparer.Ordinal);
            var assembly = typeof(Localization).Assembly;
            foreach (var resourceName in new[] { "LocalizationStrings.tsv", "LocalizationExtra.tsv" })
            {
                try
                {
                    using (Stream stream = assembly.GetManifestResourceStream(resourceName))
                    {
                        if (stream == null)
                            continue;
                        using (var reader = new StreamReader(stream, new UTF8Encoding(false)))
                        {
                            string line;
                            while ((line = reader.ReadLine()) != null)
                            {
                                if (line.Length == 0 || line[0] == '#' || line[0] == '\uFEFF')
                                    continue;
                                int tab = line.IndexOf('\t');
                                if (tab <= 0)
                                    continue;
                                string key = Unescape(line.Substring(0, tab));
                                string value = Unescape(line.Substring(tab + 1));
                                if (key.Length > 0 && value.Length > 0)
                                    map[key] = value;
                            }
                        }
                    }
                }
                catch
                {
                }
            }
            return map;
        }

        private static string Unescape(string text)
        {
            if (string.IsNullOrEmpty(text) || text.IndexOf('\\') < 0)
                return text;
            var builder = new StringBuilder(text.Length);
            for (int i = 0; i < text.Length; i++)
            {
                char c = text[i];
                if (c == '\\' && i + 1 < text.Length)
                {
                    char next = text[i + 1];
                    if (next == 'n') { builder.Append('\n'); i++; continue; }
                    if (next == 'r') { builder.Append('\r'); i++; continue; }
                    if (next == 't') { builder.Append('\t'); i++; continue; }
                    if (next == '\\') { builder.Append('\\'); i++; continue; }
                }
                builder.Append(c);
            }
            return builder.ToString();
        }

        private sealed class PatternRule
        {
            internal Regex Pattern;
            internal string Replacement;
        }

        private static void AddPattern(List<PatternRule> list, string pattern, string replacement)
        {
            list.Add(new PatternRule {
                Pattern = new Regex(pattern, RegexOptions.Singleline | RegexOptions.CultureInvariant),
                Replacement = replacement
            });
        }

        private static List<PatternRule> BuildPatterns()
        {
            var list = new List<PatternRule>();
            AddPattern(list, @"^当前版本 (.+)$", "Current version $1");
            AddPattern(list, @"^修改时间 (.+)$", "Modified $1");
            AddPattern(list, @"^可更新至 (.*)$", "Update available: $1");
            AddPattern(list, @"^(\d+) 条密码$", "$1 passwords");
            AddPattern(list, @"^「(.+?)」请输入 (\d+) 到 (\d+) 之间的整数，已恢复有效值。$", "\"$1\" must be an integer between $2 and $3; restored a valid value.");
            AddPattern(list, @"^配置已导入。原配置已备份到程序目录中的「(.+)」。$", "Settings imported. The previous settings were backed up to \"$1\" in the program folder.");
            AddPattern(list, @"^保存设置失败。 (.*)$", "Failed to save settings. $1");
            AddPattern(list, @"^设置保存失败，是否关闭窗口？\n\n(.*)$", "Failed to save settings. Close the window anyway?\n\n$1");
            AddPattern(list, @"^删除空分类「(.+)」？$", "Delete empty category \"$1\"?");
            AddPattern(list, @"^(.*?) 菜单名称设为「(.+?)」。$", "$1 Menu name set to \"$2\".");
            AddPattern(list, @"^(.*) 等 (\d+) 项$", "$1 (+$2 more)");
            AddPattern(list, @"^总耗时 ≥ (.+)$", "Total time ≥ $1");
            AddPattern(list, @"^总耗时 (.+)$", "Total time $1");
            AddPattern(list, @"^共 (\d+) 条记录$", "$1 records");
            AddPattern(list, @"^共 (\d+) 条记录（筛选出 (\d+) 条）$", "$1 records ($2 shown)");
            AddPattern(list, @"^另有 (\d+) 项未显示，可切到「文字详情」查看$", "$1 more items not shown; switch to Text details to view");
            AddPattern(list, @"^开始 \+(\d+(?:\.\d+)?) 毫秒，持续 (\d+(?:\.\d+)?) 毫秒$", "Start +$1 ms, duration $2 ms");
            AddPattern(list, @"^(\d+(?:\.\d+)?) 毫秒(.*)$", "$1 ms$2");
            AddPattern(list, @"^(\d+(?:\.\d+)?) 秒$", "$1 s");
            AddPattern(list, @"^(\d+(?:\.\d+)?) 秒(.*)$", "$1 s$2");
            AddPattern(list, @"^(\d+) 分 ?(.*)$", "$1 min $2");
            AddPattern(list, @"^(.+)，未测量$", "$1, not measured");
            AddPattern(list, @"^(.+)，最耗时$", "$1, slowest");
            AddPattern(list, @"^展开剩余 (\d+) 条$", "Show $1 more");
            AddPattern(list, @"^文件夹中的 (.+) 无法读取，请检查权限。$", "Cannot read $1 in folder; check permissions.");
            AddPattern(list, @"^文件夹中没有「(.+)」。$", "No such file in folder: \"$1\".");
            AddPattern(list, @"^无法识别环境变量 (.+?)，请检查变量名或填写完整路径。$", "Unrecognized environment variable $1; check the variable name or enter a full path.");
            AddPattern(list, @"^打开(.+)$", "Open $1");
            AddPattern(list, @"^显示(.+)$", "Show $1");
            AddPattern(list, @"^界面语言$", "Interface language");
            AddPattern(list, @"^语言$", "Language");
            AddPattern(list, @"^简体中文$", "简体中文");
            AddPattern(list, @"^主页设置$", "Home settings");
            AddPattern(list, @"^(.+)设置$", "$1 settings");
            AddPattern(list, @"^(.*)，已选中；当前显示(.*)$", "$1, selected; currently $2");
            AddPattern(list, @"^(.*)；当前显示(.*)$", "$1; currently $2");
            AddPattern(list, @"^当前显示(.*)$", "Currently $1");
            AddPattern(list, @"^清空失败：(.*)$", "Clear failed: $1");
            AddPattern(list, @"^复制失败：(.*)$", "Copy failed: $1");
            AddPattern(list, @"^打开目录失败：(.*)$", "Open folder failed: $1");
            AddPattern(list, @"^打开产物失败：(.*)$", "Open output failed: $1");
            AddPattern(list, @"^检查: (.+)$", "Check: $1");
            AddPattern(list, @"^任务 (\d+)：(.+)$", "Task $1: $2");
            AddPattern(list, @"^折叠或展开 (.+)$", "Collapse or expand $1");
            AddPattern(list, @"^共 (\d+) 项 / (.+)$", "$1 items / $2");
            AddPattern(list, @"^(\d+) 个文件 / (.+)$", "$1 files / $2");
            // AHK/task/watch dynamic messages shared with Settings UI.
            AddPattern(list, @"^未知设置项：(.*)$", "Unknown setting: $1");
            AddPattern(list, @"^未知设置列表：(.*)$", "Unknown setting list: $1");
            AddPattern(list, @"^找不到文件：(.*)$", "File not found: $1");
            AddPattern(list, @"^源文件或文件夹已不存在：(.*)$", "Source file or folder no longer exists: $1");
            AddPattern(list, @"^无法打开缓存文件夹：(.*)$", "Cannot open cache folder: $1");
            AddPattern(list, @"^监视文件夹不存在：(.*)$", "Watch folder does not exist: $1");
            AddPattern(list, @"^启动更新失败：(.*)$", "Failed to start update: $1");
            AddPattern(list, @"^启动回滚失败：(.*)$", "Failed to start rollback: $1");
            AddPattern(list, @"^清理失效处理标记失败：(.*)$", "Failed to clean stale markers: $1");
            AddPattern(list, @"^保存设置失败：(.*)$", "Failed to save settings: $1");
            AddPattern(list, @"^密码库读取失败：(.*)$", "Failed to read password library: $1");
            AddPattern(list, @"^已按字典格式导出 (\d+) 条密码$", "Exported $1 passwords in dictionary format");
            AddPattern(list, @"^已导入 (\d+) 条密码$", "Imported $1 passwords");
            AddPattern(list, @"^已清理 (\d+) 个预览缓存文件。$", "Cleared $1 preview cache files.");
            AddPattern(list, @"^已清理 (\d+) 条失效处理标记，仍存在的产物标记已保留。$", "Cleaned $1 stale markers; markers for existing outputs were kept.");
            AddPattern(list, @"^已清理旧版 SmartZip 菜单项：(.*)$", "Cleaned legacy SmartZip menu entries: $1");
            AddPattern(list, @"^同名 SmartZip 右键键归属不明或属于其他程序，已保留未改写：(.*)$", "Context-menu key with the same name is unowned or belongs to another program; kept unchanged: $1");
            AddPattern(list, @"^监视设置已保存，但后台进程操作失败：(.*)$", "Watch settings saved, but background process operation failed: $1");
            AddPattern(list, @"^注册表备份失败：(.*)$", "Registry backup failed: $1");
            AddPattern(list, @"^无法创建注册表备份目录：(.*)$", "Cannot create registry backup folder: $1");
            AddPattern(list, @"^已保存经典菜单设置，但重启资源管理器失败：(.*)$", "Classic menu settings saved, but restarting Explorer failed: $1");
            AddPattern(list, @"^产物已移动或删除：(.*)$", "Output moved or deleted: $1");
            AddPattern(list, @"^已注册发送到菜单$", "Registered Send To menu");
            AddPattern(list, @"^已删除发送到菜单$", "Removed Send To menu");
            AddPattern(list, @"^密码库读取超时（网络共享无响应）：(.*)$", "Password library read timed out (network share not responding): $1");
            AddPattern(list, @"^密码库文件不存在，无法导出配置：(.*)$", "Password library file does not exist; cannot export settings: $1");
            AddPattern(list, @"^密码库文件不存在：(.*)$", "Password library file does not exist: $1");
            AddPattern(list, @"^正在处理，请在任务结束后再拖入文件$", "Processing; drop files again after the current task finishes");
            AddPattern(list, @"^这条任务记录已移出列表$", "This task record is no longer in the list");
            AddPattern(list, @"^发现 (\d+) 个可解压的压缩包$", "$1 archives ready to extract");
            AddPattern(list, @"^结果：成功$", "Result: Success");
            AddPattern(list, @"^结果：失败（(.*)）$", "Result: Failed ($1)");
            AddPattern(list, @"^结果：未完成（(.*)）$", "Result: Incomplete ($1)");
            AddPattern(list, @"^结果：已取消$", "Result: Cancelled");
            AddPattern(list, @"^结果：已跳过（(.*)）$", "Result: Skipped ($1)");
            AddPattern(list, @"^开始解压：(.*)$", "Extraction started: $1");
            AddPattern(list, @"^解压完成：(.+)$", "Extraction completed: $1");
            AddPattern(list, @"^复制完成：(.+)$", "Copy completed: $1");
            AddPattern(list, @"^耗时 (.*)$", "Duration $1");
            AddPattern(list, @"^经过(.+)后，(.*)$", "After $1, $2");
            AddPattern(list, @"^任务 (.*)$", "Task $1");
            AddPattern(list, @"^（当前查看）$", " (current)");
            AddPattern(list, @"^等待输入$", "Waiting for input");
            AddPattern(list, @"^排队中$", "Queued");
            AddPattern(list, @"^排队等待$", "Waiting in queue");
            AddPattern(list, @"^成功$", "Success");
            AddPattern(list, @"^失败$", "Failed");
            AddPattern(list, @"^已取消$", "Cancelled");
            AddPattern(list, @"^已跳过$", "Skipped");
            AddPattern(list, @"^部分成功$", "Partial success");
            AddPattern(list, @"^已中断$", "Interrupted");
            AddPattern(list, @"^跳过$", "Skipped");
            AddPattern(list, @"^等待$", "Waiting");
            AddPattern(list, @"^处理中$", "Processing");
            AddPattern(list, @"^已解压$", "Extracted");
            AddPattern(list, @"^解压$", "Extract");
            AddPattern(list, @"^压缩$", "Compress");
            AddPattern(list, @"^复制$", "Copy");
            AddPattern(list, @"^日志$", "Log");
            AddPattern(list, @"^选择 (.+)$", "Select $1");
            // 预览密码阶段动态计数文案（英文预览不得混入中文）。
            AddPattern(list, @"^正在尝试密码库（第 (\d+)/(\d+) 条）$", "Trying password library ($1/$2)");
            AddPattern(list, @"^正在尝试用内层压缩包密码（第 (\d+)/(\d+) 条）…$", "Trying inner archive password ($1/$2)…");
            AddPattern(list, @"^正在尝试用密码（第 (\d+)/(\d+) 条）…$", "Trying password ($1/$2)…");
            AddPattern(list, @"^密码库校验超时，已试 (\d+) 条$", "Password library check timed out after $1 attempt(s)");
            AddPattern(list, @"^密码库没有解开（已试 (\d+) 条）$", "Password library could not unlock the archive ($1 tried)");
            AddPattern(list, @"^密码库没有解开内层压缩包（已试 (\d+) 条）$", "Password library could not unlock the inner archive ($1 tried)");
            AddPattern(list, @"^密码库没有解开(.+?)（已试 (\d+) 条）$", "Password library could not unlock $1 ($2 tried)");
            AddPattern(list, @"^已知密码没有解开（已试 (\d+) 条）$", "Known passwords could not unlock the archive ($1 tried)");
            AddPattern(list, @"^已知密码没有解开内层压缩包（已试 (\d+) 条）$", "Known passwords could not unlock the inner archive ($1 tried)");
            AddPattern(list, @"^已知密码没有解开(.+?)（已试 (\d+) 条）$", "Known passwords could not unlock $1 ($2 tried)");
            AddPattern(list, @"^没有可用密码解开内层压缩包$", "No available password could unlock the inner archive");
            AddPattern(list, @"^没有可用密码解开$", "No available password could unlock the archive");
            AddPattern(list, @"^没有可用密码解开(.+)$", "No available password could unlock $1");
            AddPattern(list, @"^密码库未确认（已试 (\d+) 条，其中 (\d+) 条大条目无法快速校验）$", "Password library unconfirmed ($1 tried; $2 large entries could not be verified quickly)");
            AddPattern(list, @"^密码库未命中（已试 (\d+) 条）$", "No match in the password library ($1 tried)");
            AddPattern(list, @"^密码库没有解开内层压缩包（已试 (\d+) 条）。请输入这个压缩包的密码；取消可继续只读预览。$", "Password library could not unlock the inner archive ($1 tried). Enter the password for this archive; cancel to continue with read-only preview.");
            AddPattern(list, @"^已知密码没有解开内层压缩包（已试 (\d+) 条）。请输入这个压缩包的密码；取消可继续只读预览。$", "Known passwords could not unlock the inner archive ($1 tried). Enter the password for this archive; cancel to continue with read-only preview.");
            AddPattern(list, @"^已解压 (\d+) 个文件到 (.+)$", "Extracted $1 file(s) to $2");
            AddPattern(list, @"^解压此文件失败。\n(.*)$", "Failed to extract this file.\n$1");
            AddPattern(list, @"^批量解压失败。\n(.*)$", "Batch extraction failed.\n$1");
            AddPattern(list, @"^打开文件失败。\n(.*)$", "Failed to open file.\n$1");
            AddPattern(list, @"^无法启动智能解压。\n(.*)$", "Could not start Smart Extract.\n$1");
            AddPattern(list, @"^程序异常：(.*)$", "Program error: $1");
            return list;
        }

        internal static string Translate(string text, string language)
        {
            if (string.IsNullOrEmpty(text) || Normalize(language) != English)
                return text;
            string translated;
            if (EnglishText.TryGetValue(text, out translated))
                return translated;
            return TranslateComposite(text);
        }

        private static string TranslateInner(string text, string prefix, string suffix, string format)
        {
            if (text.Length <= prefix.Length + suffix.Length)
                return text;
            if (!text.StartsWith(prefix, StringComparison.Ordinal) || !text.EndsWith(suffix, StringComparison.Ordinal))
                return text;
            string inner = text.Substring(prefix.Length, text.Length - prefix.Length - suffix.Length);
            string translatedInner = TranslateInnerValue(inner);
            return string.Format(format, translatedInner);
        }

        private static string TranslateInnerValue(string text)
        {
            string translated;
            if (EnglishText.TryGetValue(text, out translated))
                return translated;
            for (int i = 0; i < Patterns.Count; i++)
            {
                var rule = Patterns[i];
                if (rule.Pattern.IsMatch(text))
                    return rule.Pattern.Replace(text, rule.Replacement);
            }
            return text;
        }

        private static string TranslateComposite(string text)
        {
            int menuIndex = text.IndexOf(" 菜单名称设为「", StringComparison.Ordinal);
            if (menuIndex > 0 && text.EndsWith("」。", StringComparison.Ordinal))
            {
                string description = text.Substring(0, menuIndex);
                string menuName = text.Substring(menuIndex + " 菜单名称设为「".Length,
                    text.Length - menuIndex - " 菜单名称设为「".Length - 2);
                return Translate(description, English) + " Menu name set to \"" + TranslateMenuName(menuName) + "\".";
            }
            if (text.StartsWith("打开", StringComparison.Ordinal) && text.Length > 2)
                return "Open " + TranslateInnerValue(text.Substring(2));
            if (text.StartsWith("显示", StringComparison.Ordinal) && text.Length > 2)
                return "Show " + TranslateInnerValue(text.Substring(2));
            if (text.StartsWith("应用", StringComparison.Ordinal) && text.EndsWith("设置", StringComparison.Ordinal) && text.Length > 4)
                return "Apply " + TranslateInnerValue(text.Substring(2, text.Length - 4)) + " settings";
            if (text.EndsWith("的路径状态", StringComparison.Ordinal) && text.Length > 5)
                return TranslateInnerValue(text.Substring(0, text.Length - 5)) + " path status";
            if (text.StartsWith("折叠或展开 ", StringComparison.Ordinal) && text.Length > 6)
                return "Collapse or expand " + TranslateInnerValue(text.Substring(6));
            if (text.StartsWith("任务 ", StringComparison.Ordinal))
            {
                Match taskMatch = Regex.Match(text, @"^任务 (\d+)：(.+)$");
                if (taskMatch.Success)
                    return "Task " + taskMatch.Groups[1].Value + ": " + TranslateInnerValue(taskMatch.Groups[2].Value);
            }
            if (text.StartsWith("总耗时 ≥ ", StringComparison.Ordinal))
                return "Total time ≥ " + TranslateMeasure(text.Substring(5));
            if (text.StartsWith("总耗时 ", StringComparison.Ordinal))
                return "Total time " + TranslateMeasure(text.Substring(4));
            if (text.IndexOf('，') > 0)
            {
                string[] pieces = text.Split('，');
                bool changed = false;
                for (int i = 0; i < pieces.Length; i++)
                {
                    string piece = pieces[i];
                    string translatedPiece = Translate(piece, English);
                    if (translatedPiece != piece)
                    {
                        pieces[i] = translatedPiece;
                        changed = true;
                    }
                }
                if (changed)
                    return string.Join(", ", pieces);
            }
            int colon = text.IndexOf('：');
            if (colon > 0 && colon < text.Length - 1)
            {
                string left = text.Substring(0, colon);
                string right = text.Substring(colon + 1);
                string translatedLeft = Translate(left, English);
                string translatedRight = Translate(right, English);
                if (translatedLeft != left || translatedRight != right)
                    return translatedLeft + ": " + translatedRight;
            }
            int dot = text.IndexOf(" · ", StringComparison.Ordinal);
            if (dot > 0)
            {
                string left = text.Substring(0, dot);
                string right = text.Substring(dot + 3);
                string translatedLeft = Translate(left, English);
                string translatedRight = Translate(right, English);
                if (translatedLeft != left || translatedRight != right)
                    return translatedLeft + " · " + translatedRight;
            }
            for (int i = 0; i < Patterns.Count; i++)
            {
                var rule = Patterns[i];
                if (rule.Pattern.IsMatch(text))
                    return rule.Pattern.Replace(text, rule.Replacement);
            }
            return text;
        }

        private static string TranslateMenuName(string name)
        {
            switch (name)
            {
                case "用7-Zip打开":
                case "用 7-Zip 打开":
                    return "Open with 7-Zip";
                case "智能解压":
                    return "Smart Extract";
                case "创建压缩包":
                case "压缩":
                    return "Create archive";
                case "指定文件名编码解压":
                case "手动指定代码页解压":
                    return "Extract with filename code page";
                case "打开SmartZip控制面板":
                case "打开 SmartZip 设置":
                    return "Open SmartZip Settings";
                case "解压前预览":
                    return "Preview before extraction";
                case "检查压缩包":
                    return "Check archive";
                case "解压到…":
                    return "Extract to…";
                case "解压到当前位置":
                    return "Extract here";
            }
            return name;
        }

        internal static bool HasTranslation(string text)
        {
            string ignored;
            return !string.IsNullOrEmpty(text) && EnglishText.TryGetValue(text, out ignored);
        }

        // Task detail text is sent by SmartZip.ahk as a composed multiline Chinese report.
        // Translate known labels/steps line-by-line so historical logs stay readable in English.
        internal static string TranslateDetail(string text)
        {
            if (string.IsNullOrEmpty(text) || !IsEnglish)
                return text;
            string[] lines = text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
            for (int i = 0; i < lines.Length; i++)
                lines[i] = TranslateDetailLine(lines[i]);
            return string.Join("\n", lines);
        }

        private static string TranslateDetailLine(string line)
        {
            if (line.StartsWith("- ", StringComparison.Ordinal))
            {
                string rest = line.Substring(2);
                int sep = rest.IndexOf(" · ", StringComparison.Ordinal);
                if (sep > 0)
                {
                    string namePart = rest.Substring(0, sep);
                    string tail = rest.Substring(sep + 3);
                    int sep2 = tail.IndexOf(" · ", StringComparison.Ordinal);
                    if (sep2 >= 0)
                    {
                        string measure = tail.Substring(0, sep2);
                        string status = tail.Substring(sep2 + 3);
                        return "- " + Translate(namePart, English) + " · " + TranslateMeasure(measure) + " · " + Translate(status, English);
                    }
                }
            }
            Match step = Regex.Match(line, @"^(\s*)(\d+)\.\s?(.*)$");
            if (step.Success)
                return step.Groups[1].Value + step.Groups[2].Value + ". " + TranslateStep(step.Groups[3].Value);
            string exact = Translate(line, English);
            if (exact != line)
                return exact;
            if (line.StartsWith("时间: ", StringComparison.Ordinal)) return "Time: " + line.Substring(4);
            if (line.StartsWith("操作: ", StringComparison.Ordinal)) return "Action: " + Translate(line.Substring(4), English);
            if (line.StartsWith("状态: ", StringComparison.Ordinal)) return "Status: " + Translate(line.Substring(4), English);
            if (line.StartsWith("总耗时: ", StringComparison.Ordinal)) return "Total time: " + TranslateMeasure(line.Substring(5));
            if (line.StartsWith("计时起点: ", StringComparison.Ordinal)) return "Timing start: from receiving the start command (time before first mark and MSIX entry time are excluded)";
            if (line.StartsWith("批次: ", StringComparison.Ordinal)) return "Batch: " + line.Substring(4);
            if (line.StartsWith("计时说明: ", StringComparison.Ordinal)) return "Timing note: pause time is not excluded; stage durations include pauses";
            if (line.StartsWith("结束时间未知: ", StringComparison.Ordinal)) return "End time unknown: the process was force-ended; stage end times use the last recorded event";
            if (line.StartsWith("密码: 外层 ", StringComparison.Ordinal)) return "Password: outer " + line.Substring("密码: 外层 ".Length);
            Match passwordEntry = Regex.Match(line, @"^密码: 嵌套第 (\d+) 层 (.*)$");
            if (passwordEntry.Success) return "Password: nested level " + passwordEntry.Groups[1].Value + " " + passwordEntry.Groups[2].Value;
            if (line.StartsWith("密码: ", StringComparison.Ordinal)) return "Password: " + line.Substring(4);
            if (line.StartsWith("参数: ", StringComparison.Ordinal)) return "Options: " + line.Substring(4);
            if (line.StartsWith("输入: ", StringComparison.Ordinal)) return "Input: " + line.Substring(4);
            if (line.StartsWith("产物: ", StringComparison.Ordinal)) return "Output: " + line.Substring(4);
            if (line.StartsWith("输出: ", StringComparison.Ordinal))
            {
                string rest = line.Substring(4);
                rest = Regex.Replace(rest, @"^(\d+) 个文件 / (.+?)（(\d+) 字节）$", "$1 files / $2 ($3 bytes)");
                return "Output: " + rest;
            }
            if (line.StartsWith("耗时分解（共 ", StringComparison.Ordinal))
            {
                string rest = line.Substring("耗时分解".Length);
                rest = Regex.Replace(rest, @"^（共 (\d+) 项(.*)）$", "Breakdown ($1 items$2)");
                rest = rest.Replace("，任务总耗时 ", ", total task time ");
                return "Timing " + TranslateMeasure(rest).Replace("Breakdown", "breakdown");
            }
            if (line.StartsWith("处理步骤（", StringComparison.Ordinal))
                return Regex.Replace(line, @"^处理步骤（(\d+) 项）$", "Processing steps ($1 items)");
            return TranslateStep(line);
        }

        private static string TranslateMeasure(string text)
        {
            if (string.IsNullOrEmpty(text))
                return text;
            text = Regex.Replace(text, @"(\d+(?:\.\d+)?)\s*毫秒", "$1 ms");
            text = Regex.Replace(text, @"(\d+(?:\.\d+)?)\s*秒", "$1 s");
            text = Regex.Replace(text, @"(\d+)\s*分\s*", "$1 min ");
            text = Regex.Replace(text, @"(\d+(?:\.\d+)?)\s*KB", "$1 KB");
            text = Regex.Replace(text, @"(\d+)\s*字节", "$1 bytes");
            return text;
        }

        private static string TranslateStep(string line)
        {
            line = line.Replace("压缩包所在目录", "archive folder").Replace("<tmp>", "temporary folder").Replace("临时目录", "temporary folder");
            Match archiveOffset = Regex.Match(line, @"^压缩包: (\.\w+) 偏移 (\d+)（从 0 起算）$");
            if (archiveOffset.Success)
                return "Archive: " + archiveOffset.Groups[1].Value + " offset " + archiveOffset.Groups[2].Value + " (0-based)";
            Match embeddedOffset = Regex.Match(line, @"^内嵌压缩包: (\S+) 偏移 (\d+)（从 0 起算，结束 (.*?)）$");
            if (embeddedOffset.Success)
                return "Embedded archive: " + embeddedOffset.Groups[1].Value + " offset " + embeddedOffset.Groups[2].Value + " (0-based, end " + embeddedOffset.Groups[3].Value + ")";
            if (line.StartsWith("解压完成: ", StringComparison.Ordinal)) return "Extraction complete: " + line.Substring(6);
            if (line.StartsWith("解压未成功（返回值 ", StringComparison.Ordinal))
                return Regex.Replace(line, @"^解压未成功（返回值 (-?\d+)）: (.*)$", "Extraction failed (code $1): $2");
            if (line.StartsWith("压缩完成: ", StringComparison.Ordinal)) return "Compression complete: " + line.Substring(6);
            if (line.StartsWith("压缩未成功（返回值 ", StringComparison.Ordinal))
                return Regex.Replace(line, @"^压缩未成功（返回值 (-?\d+)）: (.*)$", "Compression failed (code $1): $2");
            if (line.StartsWith("检查压缩包: ", StringComparison.Ordinal)) return "Checking archive: " + line.Substring(7);
            if (line.StartsWith("解压出 ", StringComparison.Ordinal))
                return TranslateMeasure(Regex.Replace(line, @"^解压出 (\d+) 个文件（(.*?)）$", "Extracted $1 files ($2)"));
            if (line.StartsWith("开始解压里面的压缩包: ", StringComparison.Ordinal)) return "Extracting inner archive: " + line.Substring(12);
            if (line.StartsWith("里面的压缩包解压完成: ", StringComparison.Ordinal)) return "Inner archive extracted: " + line.Substring(12);
            if (line.StartsWith("可能是分卷包: ", StringComparison.Ordinal)) return "Possible split archive: " + line.Substring(8);
            if (line.StartsWith("打开: ", StringComparison.Ordinal)) return "Open: " + line.Substring(4);
            if (line.StartsWith("移动: ", StringComparison.Ordinal)) return "Move: " + line.Substring(4);
            if (line.StartsWith("删除本地副本: ", StringComparison.Ordinal)) return "Delete local copy: " + line.Substring(8);
            if (line.StartsWith("按规则改名: ", StringComparison.Ordinal)) return "Rename by rule: " + line.Substring(7);
            if (line.StartsWith("删除: ", StringComparison.Ordinal))
            {
                string rest = line.Substring(4);
                rest = Regex.Replace(rest, @"^(.*)（命中排除规则）$", "$1 (matched exclusion rule)");
                return "Delete: " + rest;
            }
            if (line == "清理临时目录") return "Clean temporary folder";
            if (line.StartsWith("清理: ", StringComparison.Ordinal)) return "Clean: " + line.Substring(4);
            line = line.Replace("<tmp>", "temporary folder");
            line = line.Replace("临时目录", "temporary folder");
            line = line.Replace("压缩包所在目录", "archive folder");
            return line;
        }

        // ---------- WPF 运行时翻译 ----------
        private sealed class TextTrack
        {
            internal string Original;
            internal string Rendered;
        }

        private static readonly ConditionalWeakTable<DependencyObject, Dictionary<string, TextTrack>> Tracks =
            new ConditionalWeakTable<DependencyObject, Dictionary<string, TextTrack>>();

        private static void ApplyValue(DependencyObject target, string property, string current, Action<string> setter)
        {
            if (string.IsNullOrEmpty(current))
                return;
            Dictionary<string, TextTrack> map;
            if (!Tracks.TryGetValue(target, out map))
            {
                map = new Dictionary<string, TextTrack>();
                Tracks.Add(target, map);
            }
            TextTrack track;
            if (!map.TryGetValue(property, out track))
            {
                track = new TextTrack { Original = current, Rendered = current };
                map[property] = track;
            }
            else if (!string.Equals(current, track.Rendered, StringComparison.Ordinal))
            {
                track.Original = current;
                track.Rendered = current;
            }
            string next = Translate(track.Original, Current);
            if (!string.Equals(current, next, StringComparison.Ordinal))
                setter(next);
            track.Rendered = next;
        }

        private static void ApplyProperty(DependencyObject obj, string key, Func<string> getter, Action<string> setter)
        {
            string value = getter();
            if (string.IsNullOrEmpty(value))
                return;
            ApplyValue(obj, key, value, setter);
        }

        internal static void ApplyTree(DependencyObject root)
        {
            if (root == null)
                return;
            var visited = new HashSet<DependencyObject>();
            Visit(root, visited);
        }

        private static void Visit(DependencyObject obj, HashSet<DependencyObject> visited)
        {
            if (obj == null || !visited.Add(obj))
                return;
            try
            {
                var window = obj as Window;
                if (window != null)
                    ApplyProperty(window, "Title", () => window.Title, v => window.Title = v);
                var run = obj as Run;
                if (run != null)
                    ApplyProperty(run, "Text", () => run.Text, v => run.Text = v);
                var textBlock = obj as TextBlock;
                if (textBlock != null)
                    ApplyProperty(textBlock, "Text", () => textBlock.Text, v => textBlock.Text = v);
                var contentControl = obj as ContentControl;
                if (contentControl != null)
                {
                    string content = contentControl.Content as string;
                    if (content != null)
                        ApplyProperty(contentControl, "Content", () => contentControl.Content as string, v => contentControl.Content = v);
                }
                var headeredContent = obj as HeaderedContentControl;
                if (headeredContent != null)
                {
                    string header = headeredContent.Header as string;
                    if (header != null)
                        ApplyProperty(headeredContent, "Header", () => headeredContent.Header as string, v => headeredContent.Header = v);
                }
                var headeredItems = obj as HeaderedItemsControl;
                if (headeredItems != null)
                {
                    string header = headeredItems.Header as string;
                    if (header != null)
                        ApplyProperty(headeredItems, "Header", () => headeredItems.Header as string, v => headeredItems.Header = v);
                }
                var menuItem = obj as MenuItem;
                if (menuItem != null)
                {
                    string header = menuItem.Header as string;
                    if (header != null)
                        ApplyProperty(menuItem, "Header", () => menuItem.Header as string, v => menuItem.Header = v);
                }
                var grid = obj as DataGrid;
                if (grid != null)
                {
                    foreach (var column in grid.Columns)
                    {
                        string header = column.Header as string;
                        if (header != null)
                            ApplyProperty(column, "Header", () => column.Header as string, v => column.Header = v);
                        else if (column.Header is DependencyObject)
                            Visit(column.Header as DependencyObject, visited);
                    }
                }
                var element = obj as FrameworkElement;
                if (element != null)
                {
                    if (element.ToolTip is string)
                        ApplyProperty(element, "ToolTip", () => element.ToolTip as string, v => element.ToolTip = v);
                    else if (element.ToolTip is DependencyObject)
                        Visit(element.ToolTip as DependencyObject, visited);
                    if (element.ContextMenu != null)
                        Visit(element.ContextMenu, visited);
                }
                string autoName = AutomationProperties.GetName(obj);
                if (!string.IsNullOrEmpty(autoName))
                    ApplyProperty(obj, "AutomationName", () => AutomationProperties.GetName(obj), v => AutomationProperties.SetName(obj, v));
                string autoHelp = AutomationProperties.GetHelpText(obj);
                if (!string.IsNullOrEmpty(autoHelp))
                    ApplyProperty(obj, "AutomationHelp", () => AutomationProperties.GetHelpText(obj), v => AutomationProperties.SetHelpText(obj, v));
                string autoStatus = AutomationProperties.GetItemStatus(obj);
                if (!string.IsNullOrEmpty(autoStatus))
                    ApplyProperty(obj, "AutomationStatus", () => AutomationProperties.GetItemStatus(obj), v => AutomationProperties.SetItemStatus(obj, v));
            }
            catch
            {
            }

            try
            {
                if (obj is Visual || obj is System.Windows.Media.Media3D.Visual3D)
                {
                    int count = VisualTreeHelper.GetChildrenCount(obj);
                    for (int i = 0; i < count; i++)
                        Visit(VisualTreeHelper.GetChild(obj, i), visited);
                }
            }
            catch
            {
            }
            try
            {
                foreach (object child in LogicalTreeHelper.GetChildren(obj))
                {
                    var dependency = child as DependencyObject;
                    if (dependency != null)
                        Visit(dependency, visited);
                }
            }
            catch
            {
            }
            try
            {
                var contentControl = obj as ContentControl;
                if (contentControl != null && contentControl.Content is DependencyObject && !(contentControl.Content is string))
                    Visit(contentControl.Content as DependencyObject, visited);
                var decorator = obj as Decorator;
                if (decorator != null && decorator.Child != null)
                    Visit(decorator.Child, visited);
                var panel = obj as Panel;
                if (panel != null)
                {
                    foreach (UIElement child in panel.Children)
                        Visit(child, visited);
                }
                var rich = obj as RichTextBox;
                if (rich != null && rich.Document != null)
                    VisitFlowDocument(rich.Document, visited);
            }
            catch
            {
            }
        }

        private static void VisitFlowDocument(FlowDocument document, HashSet<DependencyObject> visited)
        {
            foreach (Block block in document.Blocks)
                VisitBlock(block, visited);
        }

        private static void VisitBlock(Block block, HashSet<DependencyObject> visited)
        {
            var paragraph = block as Paragraph;
            if (paragraph != null)
            {
                foreach (Inline inline in paragraph.Inlines)
                {
                    var run = inline as Run;
                    if (run != null)
                    {
                        ApplyProperty(run, "Text", () => run.Text, v => run.Text = v);
                        visited.Add(run);
                    }
                    var span = inline as Span;
                    if (span != null)
                        foreach (Inline child in span.Inlines)
                            if (child is Run)
                            {
                                var childRun = (Run)child;
                                ApplyProperty(childRun, "Text", () => childRun.Text, v => childRun.Text = v);
                                visited.Add(childRun);
                            }
                }
                return;
            }
            var section = block as Section;
            if (section != null)
                foreach (Block child in section.Blocks)
                    VisitBlock(child, visited);
        }

        internal static void Attach(Window window, Action extra = null)
        {
            if (window == null)
                return;
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(220) };
            timer.Tick += (sender, args) =>
            {
                try
                {
                    ApplyTree(window);
                    if (extra != null)
                        extra();
                }
                catch
                {
                }
            };
            window.Closed += (sender, args) => timer.Stop();
            timer.Start();
            try
            {
                ApplyTree(window);
                if (extra != null)
                    extra();
            }
            catch
            {
            }
        }
    }
}
