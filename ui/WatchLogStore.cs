using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace SmartZip.Settings
{
    internal sealed class WatchLogEntry
    {
        internal string Time = "";
        internal string Path = "";
        internal string Name = "";
        internal string SourceDir = "";
        internal string Result = "";
        internal string Reason = "";
        internal string Output = "";
        internal string Mode = "";
        internal string Chain = "";

        internal string Key
        {
            get { return Time + "\t" + Path + "\t" + Result + "\t" + Reason; }
        }
    }

    /// <summary>
    /// Reads the structured watch-records.txt written by the watcher, with legacy watch.log
    /// fallback for old installations. Also clears records using the same per-file named mutex
    /// that the AHK config lock uses, so clearing can never race with the watcher append.
    /// </summary>
    internal static class WatchLogStore
    {
        [DllImport("ntdll.dll")]
        private static extern uint RtlComputeCrc32(uint initial, byte[] buffer, int length);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateMutexW(IntPtr attributes, bool initialOwner, string name);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool ReleaseMutex(IntPtr handle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr handle);

        internal static string RecordsPath(string dataDir)
        {
            return System.IO.Path.Combine(dataDir, "watch-records.txt");
        }

        internal static string LogPath(string dataDir)
        {
            return System.IO.Path.Combine(dataDir, "watch.log");
        }

        internal static string Stamp(string dataDir)
        {
            return FileStamp(RecordsPath(dataDir)) + "|" + FileStamp(LogPath(dataDir));
        }

        private static string FileStamp(string path)
        {
            try
            {
                if (!File.Exists(path))
                    return "-";
                var info = new FileInfo(path);
                return info.Length.ToString(CultureInfo.InvariantCulture) + ":" +
                    info.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture);
            }
            catch
            {
                return "-";
            }
        }

        internal static List<WatchLogEntry> Load(string dataDir)
        {
            var entries = new List<WatchLogEntry>();
            string records = RecordsPath(dataDir);
            if (File.Exists(records))
            {
                string text = ReadTextWithRetry(records);
                if (text.Length > 0 && text[0] == '\uFEFF')
                    text = text.Substring(1);
                foreach (string rawLine in text.Split(new[] { '\n' }))
                {
                    string line = rawLine.TrimEnd('\r');
                    if (line.Length == 0)
                        continue;
                    string[] fields = line.Split('\t');
                    if (fields.Length < 8 || fields[0] != "record")
                        continue;
                    string path = Decode(fields[2]);
                    if (path.Length == 0)
                        continue;
                    entries.Add(new WatchLogEntry {
                        Time = Decode(fields[1]),
                        Path = path,
                        Name = Decode(fields[3]),
                        SourceDir = Decode(fields[4]),
                        Result = Decode(fields[5]),
                        Reason = Decode(fields[6]),
                        Output = Decode(fields[7]),
                        Mode = fields.Length > 8 ? Decode(fields[8]) : "",
                        Chain = fields.Length > 9 ? Decode(fields[9]) : ""
                    });
                }
                return entries;
            }

            string log = LogPath(dataDir);
            if (File.Exists(log))
                ParseLegacyLog(ReadTextWithRetry(log), entries);
            return entries;
        }

        private static void ParseLegacyLog(string text, List<WatchLogEntry> entries)
        {
            if (text.Length > 0 && text[0] == '\uFEFF')
                text = text.Substring(1);
            var started = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (string rawLine in text.Split(new[] { '\n' }))
            {
                string line = rawLine.TrimEnd('\r');
                Match header = Regex.Match(line, @"^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*(.*)$");
                if (!header.Success)
                    continue;
                string time = header.Groups[1].Value;
                string msg = header.Groups[2].Value;
                string path = "";
                string result = "";
                string reason = "";
                Match match;
                if ((match = Regex.Match(msg, @"^自动解压完成:\s*(.+)$")).Success)
                {
                    path = match.Groups[1].Value;
                    result = "已解压";
                }
                else if ((match = Regex.Match(msg, @"^跳过加密压缩包(?:（自动尝试密码失败）)?:\s*(.+)$")).Success)
                {
                    string rest = match.Groups[1].Value;
                    reason = "加密压缩包";
                    Match split = Regex.Match(rest, @"^(.+?)\s+/\s+(.+)$");
                    if (split.Success)
                    {
                        path = split.Groups[1].Value;
                        reason = split.Groups[2].Value;
                    }
                    else
                        path = rest;
                    result = "跳过";
                }
                else if ((match = Regex.Match(msg, @"^自动解压失败:\s*(.+?)\s+/\s*(.+)$")).Success)
                {
                    path = match.Groups[1].Value;
                    reason = match.Groups[2].Value;
                    result = "失败";
                }
                else if ((match = Regex.Match(msg, @"^无法读取压缩包:\s*(.+)$")).Success)
                {
                    path = match.Groups[1].Value;
                    reason = "无法读取压缩包";
                    result = "失败";
                }
                else if ((match = Regex.Match(msg, @"^分卷还没到齐:\s*(.+)$")).Success)
                {
                    path = match.Groups[1].Value;
                    reason = "分卷还没到齐";
                    result = "等待";
                }
                else if ((match = Regex.Match(msg, @"^解压时发现分卷未到齐，等待后重试:\s*(.+?)\s+/\s*(.+)$")).Success)
                {
                    path = match.Groups[1].Value;
                    reason = match.Groups[2].Value;
                    result = "等待";
                }
                else if ((match = Regex.Match(msg, @"^开始自动解压:\s*(.+)$")).Success)
                {
                    started[match.Groups[1].Value] = time;
                }
                if (result.Length == 0)
                    continue;
                started.Remove(path);
                entries.Add(MakeLegacyEntry(time, path, result, reason));
            }
            foreach (var pair in started)
                entries.Add(MakeLegacyEntry(pair.Value, pair.Key, "处理中", ""));
        }

        private static WatchLogEntry MakeLegacyEntry(string time, string path, string result, string reason)
        {
            string sourceDir = "";
            string name = "";
            try
            {
                name = System.IO.Path.GetFileName(path);
                sourceDir = System.IO.Path.GetDirectoryName(path) ?? "";
            }
            catch { }
            return new WatchLogEntry {
                Time = time, Path = path, Name = name, SourceDir = sourceDir,
                Result = result, Reason = reason, Output = ""
            };
        }

        private static string ReadTextWithRetry(string path)
        {
            for (int attempt = 0; attempt < 8; attempt++)
            {
                try
                {
                    using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var reader = new StreamReader(stream, new UTF8Encoding(false), true))
                        return reader.ReadToEnd();
                }
                catch (IOException)
                {
                    Thread.Sleep(20);
                }
                catch (UnauthorizedAccessException)
                {
                    Thread.Sleep(20);
                }
            }
            return "";
        }

        private static string Decode(string value)
        {
            return value.Replace("%0A", "\n").Replace("%0D", "\r").Replace("%09", "\t").Replace("%25", "%");
        }

        internal static void Clear(string dataDir)
        {
            Directory.CreateDirectory(dataDir);
            string records = RecordsPath(dataDir);
            WithFileLock(records, () =>
            {
                WriteAtomic(records, "version\t1\r\n");
                // Raw log is kept for compatibility but clearing the visible history also clears it,
                // otherwise a later fallback could surface old lines again.
                string log = LogPath(dataDir);
                for (int attempt = 0; attempt < 5; attempt++)
                {
                    try
                    {
                        if (File.Exists(log))
                            File.Delete(log);
                        break;
                    }
                    catch (IOException)
                    {
                        Thread.Sleep(30);
                    }
                    catch (UnauthorizedAccessException)
                    {
                        Thread.Sleep(30);
                    }
                }
            });
        }

        private static void WriteAtomic(string path, string text)
        {
            string temp = path + ".tmp." + System.Diagnostics.Process.GetCurrentProcess().Id.ToString(CultureInfo.InvariantCulture);
            try
            {
                File.WriteAllText(temp, text, new UTF8Encoding(false));
                if (File.Exists(path))
                    File.Replace(temp, path, null);
                else
                    File.Move(temp, path);
            }
            finally
            {
                try { if (File.Exists(temp)) File.Delete(temp); } catch { }
            }
        }

        // Same named mutex as AHK WithConfigFileLock(path, ...): Local\SmartZip.Config.<crc32(lower path)>.
        private static void WithFileLock(string path, Action action)
        {
            string keyPath = path.ToLowerInvariant();
            byte[] bytes = Encoding.Unicode.GetBytes(keyPath);
            uint crc = RtlComputeCrc32(0, bytes, bytes.Length);
            string name = "Local\\SmartZip.Config." + crc.ToString(CultureInfo.InvariantCulture);
            IntPtr mutex = CreateMutexW(IntPtr.Zero, false, name);
            if (mutex == IntPtr.Zero)
                throw new IOException("记录文件暂时无法访问，请稍后重试。");
            bool acquired = false;
            try
            {
                uint state = WaitForSingleObject(mutex, 15000);
                if (state != 0 && state != 0x80)
                    throw new IOException("记录文件暂时无法访问，请稍后重试。");
                acquired = true;
                action();
            }
            finally
            {
                if (acquired)
                    ReleaseMutex(mutex);
                CloseHandle(mutex);
            }
        }
    }
}
