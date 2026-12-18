using System;
using System.Collections.Concurrent;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Markup;
using Microsoft.Win32.SafeHandles;

namespace SmartZip.Settings
{
    internal static partial class Program
    {
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out uint processId);

        [STAThread]
        private static void Main(string[] args)
        {
            if (args.Length >= 1 && args[0] == "--watch-log")
            {
                RunWatchLogStandalone(args);
                return;
            }
            uint hostId;
            if ((args.Length < 2 || args.Length > 4) || !uint.TryParse(args[1], out hostId))
            {
                MessageBox.Show("请运行 SmartZip.exe 打开设置。", "SmartZip", MessageBoxButton.OK, MessageBoxImage.Information);
                return;
            }

            try
            {
                using (var pipe = new NamedPipeClientStream(".", args[0], PipeDirection.InOut, PipeOptions.Asynchronous))
                {
                    pipe.Connect(5000);
                    uint serverId;
                    if (!GetNamedPipeServerProcessId(pipe.SafePipeHandle, out serverId) || serverId != hostId)
                        throw new IOException("设置连接的进程不匹配。");

                    var app = LoadApplication();
                    string mode = args.Length > 2 ? args[2] : "settings";
                    string appearance = args.Length > 3 ? args[3] : "";
                    if (mode == "settings")
                        RunWindow(app, pipe, appearance);
                    else
                        RunToolWindow(app, pipe, mode, appearance);
                }
            }
            catch (Exception error)
            {
                MessageBox.Show(error.Message, "SmartZip 设置", MessageBoxButton.OK, MessageBoxImage.Error);
            }
        }

        private static void RunWatchLogStandalone(string[] args)
        {
            try
            {
                string dataDir = args.Length > 1 && args[1].Length > 0
                    ? args[1]
                    : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SmartZip");
                string appearance = args.Length > 2 ? args[2] : "";
                var app = LoadApplication();
                SettingsTheme.SetMode(SettingsTheme.ParseMode(appearance));
                SettingsTheme.Apply(app, SettingsTheme.EffectiveDark);
                var watchLog = new WatchLogWindow(dataDir);
                app.Run(watchLog.Window);
            }
            catch (Exception error)
            {
                MessageBox.Show(error.Message, "SmartZip 监视记录", MessageBoxButton.OK, MessageBoxImage.Error);
            }
        }

        private static Application LoadApplication()
        {
            // 勾选框的键盘焦点圈依赖这个类挂的输入层处理器；先触发静态构造再解析样式。
            SettingsKeyboardFocus.Initialize();
            var app = new Application();
            using (var resources = typeof(Program).Assembly.GetManifestResourceStream("SettingsStyles.xaml"))
                app.Resources = (ResourceDictionary)XamlReader.Load(resources);
            using (var controls = typeof(Program).Assembly.GetManifestResourceStream("SettingsControls.xaml"))
                app.Resources.MergedDictionaries.Add((ResourceDictionary)XamlReader.Load(controls));
            return app;
        }

        private static void RunWindow(Application app, NamedPipeClientStream pipe, string appearance = "")
        {
            // 外观在窗口构造前就定好：调色板、DWM 明暗和 Mica 从第一帧起就是目标主题。
            // 不能等 ini 通过管道传过来再切，否则夜间打开浅色主题会先闪一帧深色。
            SettingsTheme.SetMode(SettingsTheme.ParseMode(appearance));
            SettingsTheme.Apply(app, SettingsTheme.EffectiveDark);
            using (var outgoing = new BlockingCollection<string>())
            {
                var window = new SettingsWindow(values => outgoing.Add(Encode(values)));
                var encoding = new UnicodeEncoding(false, false);
                var writer = new Thread(() =>
                {
                    try
                    {
                        using (var stream = new StreamWriter(pipe, encoding, 4096, true))
                        {
                            stream.NewLine = "\n";
                            foreach (string line in outgoing.GetConsumingEnumerable())
                            {
                                stream.WriteLine(line);
                                stream.Flush();
                            }
                        }
                    }
                    catch (IOException) { window.Dispatcher.BeginInvoke(new Action(window.Disconnect)); }
                }) { IsBackground = true };
                var reader = new Thread(() =>
                {
                    try
                    {
                        using (var stream = new StreamReader(pipe, encoding, false, 4096, true))
                        {
                            string line;
                            while ((line = stream.ReadLine()) != null)
                            {
                                string[] fields = line.Split('\t').Select(Decode).ToArray();
                                window.Dispatcher.BeginInvoke(new Action(() => window.Receive(fields)));
                            }
                        }
                    }
                    catch (IOException) { }
                    catch (ObjectDisposedException) { }
                    finally { window.Dispatcher.BeginInvoke(new Action(window.Disconnect)); }
                }) { IsBackground = true };

                writer.Start();
                reader.Start();
                outgoing.Add("ready");
                app.Run(window);
                if (window.ExitCommand != null)
                    outgoing.Add(window.ExitCommand);
                outgoing.CompleteAdding();
                writer.Join(1500);
            }
        }

        // One UTF-16 line per message. Escape separators and preserve arbitrary paths and rules.
        private static string Encode(string[] fields)
        {
            return string.Join("\t", fields.Select(value => value.Replace("%", "%25").Replace("\t", "%09")
                .Replace("\r", "%0D").Replace("\n", "%0A")));
        }

        private static string Decode(string value)
        {
            return value.Replace("%0A", "\n").Replace("%0D", "\r").Replace("%09", "\t").Replace("%25", "%");
        }
    }
}
