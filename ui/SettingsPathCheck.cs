using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private const int PathCheckDelayMilliseconds = 450;
        // Keep the spinner visible long enough that a fast local check cannot flash the
        // red exclamation before the user has seen the loading state.
        private const int PathCheckMinimumSpinnerMilliseconds = 600;
        // Directory/File probes on a dead UNC share can block on the SMB stack for minutes.
        // Local checks keep the short timeout; network paths get a longer budget because the
        // first SMB/NAS wake-up can take several seconds even when the folder is reachable.
        // A late probe result is still accepted if the field hasn't been edited/rechecked.
        private const int PathCheckTimeoutMilliseconds = 4000;
        private const int NetworkPathCheckTimeoutMilliseconds = 12000;
        private const int NetworkPathRetryDelayMilliseconds = 250;
        private readonly List<PathFieldState> pathChecks = new List<PathFieldState>();

        private static readonly DoubleAnimation PathSpinnerAnimation = CreatePathSpinnerAnimation();

        private enum PathCheckKind
        {
            Folder,
            CreatableFolder,
            SevenZipFolder,
            TarTool,
            WinRar,
            MojibakeTool,
            IconFile,
            VaultFile,
            DictionaryFile
        }

        private enum PathCheckState
        {
            Empty,
            Checking,
            Valid,
            Invalid,
            Deferred
        }

        private sealed class PathFieldState
        {
            internal string Label;
            internal TextBox Input;
            internal TextBlock Indicator;
            internal Button Host;
            internal DispatcherTimer Timer;
            internal int Version;
            internal PathCheckKind Kind;
            internal bool InFlight;
            internal string InFlightText;
            internal int StartedAt;
        }

        private sealed class PathCheckResult
        {
            internal static readonly PathCheckResult Hidden = new PathCheckResult { State = PathCheckState.Empty };
            internal static readonly PathCheckResult Checking = new PathCheckResult { State = PathCheckState.Checking, Message = "正在检测路径…" };
            internal static readonly PathCheckResult Deferred = new PathCheckResult { State = PathCheckState.Deferred };
            internal PathCheckState State;
            internal string Message;
        }

        private static PathCheckResult Valid(string message)
        {
            return new PathCheckResult { State = PathCheckState.Valid, Message = message };
        }

        private static PathCheckResult Invalid(string message)
        {
            return new PathCheckResult { State = PathCheckState.Invalid, Message = message };
        }

        private static DoubleAnimation CreatePathSpinnerAnimation()
        {
            var animation = new DoubleAnimation(0, 360, TimeSpan.FromMilliseconds(900))
            {
                RepeatBehavior = RepeatBehavior.Forever
            };
            animation.Freeze();
            return animation;
        }

        private static ControlTemplate PathStatusTemplate()
        {
            var template = new ControlTemplate(typeof(Button));
            var border = new FrameworkElementFactory(typeof(Border));
            border.SetValue(Border.BackgroundProperty, Brushes.Transparent);
            border.SetValue(Border.CornerRadiusProperty, new CornerRadius(4));
            var presenter = new FrameworkElementFactory(typeof(ContentPresenter));
            presenter.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
            presenter.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
            border.AppendChild(presenter);
            template.VisualTree = border;
            return template;
        }

        /// <summary>
        /// Adds the read-state marker shown right after a path box. The marker is a real
        /// button so the user can retry a check with a click; while a check is running it
        /// rotates a spinner and never flashes the previous failure state.
        /// </summary>
        private FrameworkElement PathStatus(string key, string label, TextBox input)
        {
            var indicator = new TextBlock {
                Width = 20, FontSize = 14, TextAlignment = TextAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false,
                FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                RenderTransformOrigin = new Point(0.5, 0.5),
                RenderTransform = new RotateTransform(0)
            };
            var host = new Button {
                Width = 22, Height = 24, Padding = new Thickness(0), Margin = new Thickness(8, 0, 0, 0),
                Background = Brushes.Transparent, BorderThickness = new Thickness(0),
                Focusable = false, IsTabStop = false, Cursor = Cursors.Hand,
                VerticalAlignment = VerticalAlignment.Center,
                Content = indicator, HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
                Template = PathStatusTemplate(), ToolTip = label + "的路径状态"
            };
            AutomationProperties.SetName(host, label + "的路径状态");
            var state = new PathFieldState {
                Label = label, Input = input, Indicator = indicator, Host = host, Kind = PathKindFor(key),
                Timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(PathCheckDelayMilliseconds) }
            };
            // Switch to the loading state on pointer-down, one input event earlier than Click
            // (mouse-up), so a click on a settled failure marker never leaves the red
            // exclamation on screen while the user is pressing the button.
            host.PreviewMouseLeftButtonDown += (sender, args) => BeginPathCheck(state);
            host.Click += (sender, args) => BeginPathCheck(state);
            state.Timer.Tick += (sender, args) =>
            {
                state.Timer.Stop();
                BeginPathCheck(state);
            };
            input.TextChanged += (sender, args) =>
            {
                state.Timer.Stop();
                state.Version++;
                state.InFlight = false;
                state.InFlightText = null;
                if (NormalizePathText(input.Text).Length == 0)
                {
                    ShowPathCheck(state, PathCheckResult.Hidden);
                    return;
                }
                ShowPathCheck(state, PathCheckResult.Checking);
                state.Timer.Start();
            };
            input.LostKeyboardFocus += (sender, args) =>
            {
                NormalizePathInput(input);
                if (!state.Timer.IsEnabled)
                    return;
                state.Timer.Stop();
                BeginPathCheck(state);
            };
            pathChecks.Add(state);
            return host;
        }

        private static PathCheckKind PathKindFor(string key)
        {
            switch (key)
            {
                case "zipDir": return PathCheckKind.SevenZipFolder;
                case "copyToDir": return PathCheckKind.CreatableFolder;
                case "bsdtarExe": return PathCheckKind.TarTool;
                case "winrarDir": return PathCheckKind.WinRar;
                case "mojibakeExe": return PathCheckKind.MojibakeTool;
                case "icon": return PathCheckKind.IconFile;
                case "vaultPath": return PathCheckKind.VaultFile;
                case "passDictFile": return PathCheckKind.DictionaryFile;
                case "passFiles": return PathCheckKind.DictionaryFile;
                default: return PathCheckKind.Folder;
            }
        }

        private void RefreshPathChecks()
        {
            foreach (var state in pathChecks)
            {
                state.Timer.Stop();
                BeginPathCheck(state);
            }
        }

        /// <summary>
        /// Copies pasted/typed paths can carry leading or trailing whitespace, including
        /// full-width/NBSP characters in Chinese input. Hand-typed and picked paths must be
        /// normalized the same way before checking or saving.
        /// </summary>
        private static bool IsPathTrimChar(char c)
        {
            return char.IsWhiteSpace(c) || c == '\uFEFF' || c == '\u200B';
        }

        private static string NormalizePathText(string raw)
        {
            if (string.IsNullOrEmpty(raw))
                return "";
            int start = 0;
            int end = raw.Length;
            while (start < end && IsPathTrimChar(raw[start]))
                start++;
            while (end > start && IsPathTrimChar(raw[end - 1]))
                end--;
            return start == 0 && end == raw.Length ? raw : raw.Substring(start, end - start);
        }

        private static bool IsNetworkPathText(string raw)
        {
            if (string.IsNullOrEmpty(raw))
                return false;
            string text = NormalizePathText(raw);
            return text.StartsWith("\\\\", StringComparison.Ordinal) || text.StartsWith("//", StringComparison.Ordinal);
        }

        private static int PathCheckTimeoutFor(string raw)
        {
            // 仅测试用：无头/VM 用例用环境变量模拟慢网络与缩短超时，生产不设置时走默认值。
            string overrideText = Environment.GetEnvironmentVariable("SMARTZIP_PATHCHECK_TIMEOUT_MS");
            int overrideMs;
            if (!string.IsNullOrEmpty(overrideText) && int.TryParse(overrideText, out overrideMs)
                && overrideMs >= 100 && overrideMs <= 120000)
                return overrideMs;
            return IsNetworkPathText(raw) ? NetworkPathCheckTimeoutMilliseconds : PathCheckTimeoutMilliseconds;
        }

        private static int PathCheckDelayForTest()
        {
            string delayText = Environment.GetEnvironmentVariable("SMARTZIP_PATHCHECK_DELAY_MS");
            int delayMs;
            if (!string.IsNullOrEmpty(delayText) && int.TryParse(delayText, out delayMs)
                && delayMs > 0 && delayMs <= 120000)
                return delayMs;
            return 0;
        }

        private static bool DirectoryExistsForCheck(string path)
        {
            if (Directory.Exists(path))
                return true;
            if (!IsNetworkPathText(path))
                return false;
            Thread.Sleep(NetworkPathRetryDelayMilliseconds);
            return Directory.Exists(path);
        }

        private static bool FileExistsForCheck(string path)
        {
            if (File.Exists(path))
                return true;
            if (!IsNetworkPathText(path))
                return false;
            Thread.Sleep(NetworkPathRetryDelayMilliseconds);
            return File.Exists(path);
        }

        private static void NormalizePathInput(TextBox input)
        {
            if (input == null)
                return;
            string raw = input.Text ?? "";
            string normalized = NormalizePathText(raw);
            if (string.Equals(raw, normalized, StringComparison.Ordinal))
                return;
            int caret = input.CaretIndex;
            int removedFromStart = 0;
            while (removedFromStart < raw.Length && IsPathTrimChar(raw[removedFromStart]))
                removedFromStart++;
            input.Text = normalized;
            input.CaretIndex = Math.Max(0, Math.Min(normalized.Length, caret - removedFromStart));
        }

        private void BeginPathCheck(PathFieldState state)
        {
            string text = NormalizePathText(state.Input.Text);
            if (text.Length == 0)
            {
                state.Version++;
                state.InFlight = false;
                state.InFlightText = null;
                ShowPathCheck(state, PathCheckResult.Hidden);
                return;
            }
            // A click during a running check just re-shows the spinner; it must not stack
            // another task or restart the timer for the same text.
            if (state.InFlight && state.InFlightText == text)
            {
                ShowPathCheck(state, PathCheckResult.Checking);
                return;
            }

            state.Version++;
            int version = state.Version;
            state.InFlight = true;
            state.InFlightText = text;
            state.StartedAt = Environment.TickCount;
            ShowPathCheck(state, PathCheckResult.Checking);
            PathCheckKind kind = state.Kind;
            string root = parentFolder ?? "";
            int timeoutMs = PathCheckTimeoutFor(text);
            int delayMs = PathCheckDelayForTest();
            Task<PathCheckResult> evaluation = Task.Factory.StartNew(() =>
            {
                if (delayMs > 0)
                    Thread.Sleep(delayMs);
                return EvaluatePathCheck(kind, text, root);
            }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
            Task.Factory.StartNew(() =>
            {
                PathCheckResult result;
                bool finished;
                try
                {
                    finished = evaluation.Wait(timeoutMs);
                }
                catch (Exception)
                {
                    finished = true;
                }
                if (!finished)
                {
                    result = Invalid("路径检查超时，网络位置可能不可达或响应太慢。");
                    // 慢但最终可达的网络路径：在字段未改动、未重新检查的前提下，
                    // 允许迟到的探测结果把超时红标纠正为真实结果，避免一次冷启动超时后一直误报。
                    evaluation.ContinueWith(done =>
                    {
                        if (done.IsFaulted || done.IsCanceled)
                            return;
                        PathCheckResult lateResult = done.Result;
                        try
                        {
                            Dispatcher.BeginInvoke(new Action(() =>
                            {
                                if (state.Version == version
                                    && string.Equals(NormalizePathText(state.Input.Text), text, StringComparison.Ordinal))
                                    ShowPathCheck(state, lateResult);
                            }));
                        }
                        catch (InvalidOperationException)
                        {
                            // The settings window is closing; the late result is no longer needed.
                        }
                    }, TaskScheduler.Default);
                }
                else
                {
                    try
                    {
                        result = evaluation.Result;
                    }
                    catch (Exception)
                    {
                        result = Invalid("检测路径时出错。");
                    }
                }
                int wait = PathCheckMinimumSpinnerMilliseconds - (Environment.TickCount - state.StartedAt);
                if (wait > 0)
                    Thread.Sleep(wait);
                try
                {
                    Dispatcher.BeginInvoke(new Action(() =>
                    {
                        if (state.Version == version && string.Equals(NormalizePathText(state.Input.Text), text, StringComparison.Ordinal))
                        {
                            state.InFlight = false;
                            state.InFlightText = null;
                            ShowPathCheck(state, result);
                        }
                    }));
                }
                catch (InvalidOperationException)
                {
                    // The settings window is closing; the result is no longer needed.
                }
            }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
        }

        private static void StopPathSpinner(TextBlock indicator)
        {
            var rotate = indicator.RenderTransform as RotateTransform;
            if (rotate == null)
                return;
            rotate.BeginAnimation(RotateTransform.AngleProperty, null);
            rotate.Angle = 0;
        }

        private static void ShowPathCheck(PathFieldState state, PathCheckResult result)
        {
            TextBlock indicator = state.Indicator;
            switch (result.State)
            {
                case PathCheckState.Checking:
                    indicator.Text = "\uE895";
                    indicator.SetResourceReference(TextBlock.ForegroundProperty, "IconAccent");
                    var rotate = indicator.RenderTransform as RotateTransform;
                    // A second click or a refresh during the same check must not restart the
                    // animation clock: that would make the spinner jump back to 0° and read
                    // as a flicker. Only kick the rotation off when it is not already running.
                    if (rotate != null && !rotate.HasAnimatedProperties)
                        rotate.BeginAnimation(RotateTransform.AngleProperty, PathSpinnerAnimation);
                    break;
                case PathCheckState.Valid:
                    indicator.Text = "\uE73E";
                    indicator.SetResourceReference(TextBlock.ForegroundProperty, "PathValid");
                    StopPathSpinner(indicator);
                    break;
                case PathCheckState.Invalid:
                    indicator.Text = "\uE7BA";
                    indicator.SetResourceReference(TextBlock.ForegroundProperty, "Validation");
                    StopPathSpinner(indicator);
                    break;
                default:
                    indicator.Text = "";
                    StopPathSpinner(indicator);
                    break;
            }
            indicator.ToolTip = result.Message;
            if (state.Host != null)
            {
                state.Host.ToolTip = result.Message;
                AutomationProperties.SetName(state.Host,
                    result.Message == null ? state.Label + "的路径状态" : state.Label + "：" + result.Message);
                AutomationProperties.SetHelpText(state.Host, result.Message ?? "");
            }
            AutomationProperties.SetName(indicator,
                result.Message == null ? state.Label + "的路径状态" : state.Label + "：" + result.Message);
            AutomationProperties.SetItemStatus(state.Input, result.Message ?? "");
        }

        private static PathCheckResult EvaluatePathCheck(PathCheckKind kind, string raw, string root)
        {
            string text = NormalizePathText(raw);
            if (text.Length == 0)
                return PathCheckResult.Hidden;
            if (text.IndexOf('"') >= 0)
                return Invalid("路径不能带引号，请去掉两侧的引号。");

            bool usesRoot = Regex.IsMatch(text, "%SmartZipDir%", RegexOptions.IgnoreCase);
            if (usesRoot && root.Length == 0)
                return PathCheckResult.Deferred;
            text = Regex.Replace(text, "%SmartZipDir%", root.Replace("$", "$$"), RegexOptions.IgnoreCase);
            string unknownVariable;
            text = ExpandPathVariables(text, out unknownVariable);
            if (unknownVariable != null)
                return Invalid("无法识别环境变量 " + unknownVariable + "，请检查变量名或填写完整路径。");
            if (text.IndexOfAny(Path.GetInvalidPathChars()) >= 0)
                return Invalid("路径中含有无效字符。");

            if (!Path.IsPathRooted(text))
            {
                if (root.Length == 0)
                    return PathCheckResult.Deferred;
                text = Path.Combine(root, text);
            }

            string path;
            try
            {
                path = Path.GetFullPath(text);
            }
            catch (PathTooLongException)
            {
                return Invalid("路径太长，Windows 无法识别。");
            }
            catch (Exception)
            {
                return Invalid("路径格式不正确。");
            }

            switch (kind)
            {
                case PathCheckKind.Folder:
                    return CheckFolder(path, "文件夹可读取。");
                case PathCheckKind.CreatableFolder:
                    return CheckCreatableFolder(path);
                case PathCheckKind.SevenZipFolder:
                    return CheckSevenZipFolder(path);
                case PathCheckKind.TarTool:
                    return CheckTarTool(path);
                case PathCheckKind.WinRar:
                    return CheckWinRar(path);
                case PathCheckKind.MojibakeTool:
                    return CheckMojibakeTool(path);
                case PathCheckKind.IconFile:
                    return CheckIconFile(path);
                case PathCheckKind.VaultFile:
                    return CheckVaultFile(path);
                default:
                    return CheckDictionaryFile(path);
            }
        }

        /// <summary>
        /// Expands %NAME% with the Windows environment value, the same way the running app
        /// resolves configured paths. Returns the first unknown variable so the marker can
        /// explain why the path does not work instead of just calling it missing.
        /// </summary>
        private static string ExpandPathVariables(string text, out string unknown)
        {
            unknown = null;
            foreach (Match match in Regex.Matches(text, "%([^%\\s]{1,64})%"))
            {
                if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable(match.Groups[1].Value)))
                    continue;
                unknown = match.Value;
                return text;
            }
            return Environment.ExpandEnvironmentVariables(text);
        }

        private static PathCheckResult CheckFolder(string path, string message)
        {
            if (File.Exists(path))
                return Invalid("这是文件，不是文件夹。");
            if (!DirectoryExistsForCheck(path))
                return Invalid("找不到这个文件夹。");
            if (!CanListFolder(path))
                return Invalid("文件夹存在，但没有读取权限。");
            return Valid(message);
        }

        private static PathCheckResult CheckCreatableFolder(string path)
        {
            if (File.Exists(path))
                return Invalid("这是文件，不是文件夹。");
            if (DirectoryExistsForCheck(path))
                return CanListFolder(path) ? Valid("文件夹可读取，解压结果会复制到这里。") : Invalid("文件夹存在，但没有读取权限。");

            string parent = Path.GetDirectoryName(path);
            if (string.IsNullOrEmpty(parent))
                return Invalid(IsNetworkPathText(path) ? "找不到这个网络文件夹，或网络位置不可达。" : "找不到这个文件夹。");
            if (File.Exists(parent))
                return Invalid("上级路径是文件，无法创建文件夹。");
            if (!DirectoryExistsForCheck(parent))
                return Invalid("上级文件夹不存在，无法创建这个文件夹。");
            if (!CanListFolder(parent))
                return Invalid("上级文件夹没有读取权限。");
            return Valid("文件夹尚不存在，保存后会创建。");
        }

        private static PathCheckResult CheckSevenZipFolder(string path)
        {
            if (File.Exists(path))
                return Invalid("这是文件，请选择 7-Zip 所在的文件夹。");
            if (!DirectoryExistsForCheck(path))
                return Invalid("找不到 7-Zip 安装文件夹。");
            if (!CanListFolder(path))
                return Invalid("文件夹存在，但没有读取权限。");

            string[] required = { "7z.exe", "7zG.exe", "7zFM.exe" };
            var missing = new List<string>();
            foreach (string name in required)
            {
                string file = Path.Combine(path, name);
                if (!FileExistsForCheck(file))
                    missing.Add(name);
                else if (!CanReadFile(file))
                    return Invalid("文件夹中的 " + name + " 无法读取，请检查权限。");
            }
            if (missing.Count > 0)
                return Invalid("文件夹中缺少：" + string.Join("、", missing.ToArray()) + "。");
            return Valid("已找到 7z.exe、7zG.exe、7zFM.exe。");
        }

        private static PathCheckResult CheckTarTool(string path)
        {
            if (DirectoryExistsForCheck(path))
            {
                if (!CanListFolder(path))
                    return Invalid("文件夹存在，但没有读取权限。");
                string tar = Path.Combine(path, "tar.exe");
                if (!FileExistsForCheck(tar))
                    return Invalid("文件夹中没有 tar.exe。");
                return CanReadFile(tar) ? Valid("文件夹中的 tar.exe 可读取。") : Invalid("tar.exe 无法读取，请检查权限。");
            }
            if (FileExistsForCheck(path))
                return CanReadFile(path) ? Valid("tar.exe 可读取。") : Invalid("tar.exe 无法读取，请检查权限。");
            return Invalid("找不到这个文件或文件夹。");
        }

        private static PathCheckResult CheckWinRar(string path)
        {
            if (DirectoryExistsForCheck(path))
            {
                if (!CanListFolder(path))
                    return Invalid("文件夹存在，但没有读取权限。");
                string winrar = Path.Combine(path, "WinRAR.exe");
                string unrar = Path.Combine(path, "UnRAR.exe");
                bool hasWinrar = FileExistsForCheck(winrar);
                bool hasUnrar = FileExistsForCheck(unrar);
                if (!hasWinrar && !hasUnrar)
                    return Invalid("文件夹中没有 WinRAR.exe 或 UnRAR.exe。");
                if (hasWinrar && !CanReadFile(winrar))
                    return Invalid("WinRAR.exe 无法读取，请检查权限。");
                if (hasUnrar && !CanReadFile(unrar))
                    return Invalid("UnRAR.exe 无法读取，请检查权限。");
                return Valid(hasWinrar ? "已找到 WinRAR.exe。" : "已找到 UnRAR.exe。");
            }
            if (FileExistsForCheck(path))
            {
                string name = Path.GetFileName(path);
                if (!string.Equals(name, "WinRAR.exe", StringComparison.OrdinalIgnoreCase)
                    && !string.Equals(name, "UnRAR.exe", StringComparison.OrdinalIgnoreCase))
                    return Invalid("请选择 WinRAR.exe、UnRAR.exe，或它们所在的文件夹。");
                return CanReadFile(path) ? Valid(name + " 可读取。") : Invalid(name + " 无法读取，请检查权限。");
            }
            return Invalid("找不到这个文件或文件夹。");
        }

        private static PathCheckResult CheckMojibakeTool(string path)
        {
            const string fileName = "日文乱码处理软件.exe";
            if (DirectoryExistsForCheck(path))
            {
                if (!CanListFolder(path))
                    return Invalid("文件夹存在，但没有读取权限。");
                string tool = Path.Combine(path, fileName);
                if (!FileExistsForCheck(tool))
                    return Invalid("文件夹中没有「" + fileName + "」。");
                return CanReadFile(tool) ? Valid("日文乱码处理软件可读取。") : Invalid("日文乱码处理软件无法读取，请检查权限。");
            }
            if (FileExistsForCheck(path))
                return CanReadFile(path) ? Valid("修复程序可读取。") : Invalid("修复程序无法读取，请检查权限。");
            return Invalid("找不到这个文件或文件夹。");
        }

        private static PathCheckResult CheckIconFile(string path)
        {
            if (DirectoryExistsForCheck(path))
                return Invalid("请选择图标文件，不能是文件夹。");
            if (!FileExistsForCheck(path))
                return Invalid("找不到图标文件。");
            string extension = Path.GetExtension(path);
            if (!string.Equals(extension, ".ico", StringComparison.OrdinalIgnoreCase)
                && !string.Equals(extension, ".exe", StringComparison.OrdinalIgnoreCase))
                return Invalid("图标只支持 .ico 或 .exe 文件。");
            return CanReadFile(path) ? Valid("图标文件可读取。") : Invalid("图标文件无法读取，请检查权限。");
        }

        private static PathCheckResult CheckVaultFile(string path)
        {
            if (DirectoryExistsForCheck(path))
                return Invalid("密码库位置必须是文件，不能是文件夹。");
            if (string.Equals(Path.GetFileName(path), "SmartZip.ini", StringComparison.OrdinalIgnoreCase))
                return Invalid("密码库不能使用 SmartZip.ini 文件本身。");
            if (FileExistsForCheck(path))
            {
                try
                {
                    using (new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite | FileShare.Delete))
                    {
                    }
                }
                catch (UnauthorizedAccessException)
                {
                    return Invalid("密码库文件无法写入，请检查权限或只读属性。");
                }
                catch (IOException)
                {
                    return Invalid("密码库文件正被其他程序占用。");
                }
                return Valid("密码库文件可读写。");
            }
            string parent = Path.GetDirectoryName(path);
            if (string.IsNullOrEmpty(parent) || !DirectoryExistsForCheck(parent))
                return Invalid("密码库所在的文件夹不存在。");
            return Valid("文件尚未创建，保存后会在这个位置创建。");
        }

        private static PathCheckResult CheckDictionaryFile(string path)
        {
            if (DirectoryExistsForCheck(path))
                return Invalid("字典文件必须是文本文件，不能是文件夹。");
            if (!FileExistsForCheck(path))
                return Invalid("找不到字典文件。");
            return CanReadFile(path) ? Valid("字典文件可读取。") : Invalid("字典文件无法读取，请检查权限。");
        }

        private static bool CanReadFile(string path)
        {
            int attempts = IsNetworkPathText(path) ? 2 : 1;
            for (int attempt = 0; attempt < attempts; attempt++)
            {
                try
                {
                    using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    {
                        stream.ReadByte();
                        return true;
                    }
                }
                catch (Exception)
                {
                    if (attempt + 1 >= attempts)
                        return false;
                    Thread.Sleep(NetworkPathRetryDelayMilliseconds);
                }
            }
            return false;
        }

        private static bool CanListFolder(string path)
        {
            int attempts = IsNetworkPathText(path) ? 2 : 1;
            for (int attempt = 0; attempt < attempts; attempt++)
            {
                try
                {
                    var entries = Directory.EnumerateFileSystemEntries(path).GetEnumerator();
                    try
                    {
                        entries.MoveNext();
                    }
                    finally
                    {
                        entries.Dispose();
                    }
                    return true;
                }
                catch (Exception)
                {
                    if (attempt + 1 >= attempts)
                        return false;
                    Thread.Sleep(NetworkPathRetryDelayMilliseconds);
                }
            }
            return false;
        }
    }
}
