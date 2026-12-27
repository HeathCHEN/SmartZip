using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Shell;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow : Window
    {
        private const string TaskPageTitle = "任务列表";
        private static readonly FontFamily PageTitleFont = new FontFamily("Segoe UI Variable Display, Segoe UI, Microsoft YaHei UI");
        private const string NavigateTaskListMessageName = "SmartZip.NavigateTaskList";
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern uint RegisterWindowMessageW(string lpString);
        private static readonly uint NavigateTaskListMessage = RegisterWindowMessageW(NavigateTaskListMessageName);
        private SettingsPage taskPage;
        private HwndSource windowSource;
        private readonly Action<string[]> send;
        private readonly BitmapDecoder brandIcon;
        private readonly Dictionary<string, Control> fields = new Dictionary<string, Control>();
        private readonly HashSet<string> pathFields = new HashSet<string>();
        private readonly Dictionary<string, RuleField> rules = new Dictionary<string, RuleField>();
        private readonly Dictionary<string, CheckBox[]> menus = new Dictionary<string, CheckBox[]>();
        private static readonly string[] MenuFieldKeys = { "openZipName", "unZipName", "addZipName", "unZipCPName", "panelName", "previewName", "checkZipName", "unZipToName", "unZipHereName" };
        private CheckBox classicMenuCheck;
        private Button classicMenuButton;
        private static readonly Tuple<string, string>[] MenuActions = {
            Tuple.Create("用 7-Zip 打开", "在 7-Zip 中打开压缩包。选中普通文件或文件夹时，先创建压缩包。"),
            Tuple.Create("智能解压", "按 SmartZip 当前设置解压选中的压缩包。"),
            Tuple.Create("创建压缩包", "把选中的文件或文件夹打包成压缩包。"),
            Tuple.Create("指定文件名编码解压", "先选择文件名编码再解压，适合解压后文件名出现乱码的压缩包。"),
            Tuple.Create("打开 SmartZip 设置", "打开此窗口，查看或修改 SmartZip 的设置。"),
            Tuple.Create("解压前预览", "查看文件数、解压后大小、加密状态和目录结构。"),
            Tuple.Create("检查压缩包", "检查压缩包是否完整、分卷有没有缺卷，并直接指出缺失的分卷文件名。"),
            Tuple.Create("解压到…", "先选择目标文件夹，再按当前设置把选中的压缩包解压到那里。"),
            Tuple.Create("解压到当前位置", "直接解压到压缩包所在文件夹，不再新建同名子文件夹。")
        };
        private readonly List<SettingsPage> pages = new List<SettingsPage>();
        private readonly CheckBox compactMode;
        private readonly Style settingDescriptionStyle = new Style(typeof(TextBlock));
        private readonly Grid body = new Grid();
        private readonly Grid pageHost = new Grid();
        private readonly Border windowOutline = new Border();
        private IntPtr windowHandle;
        private readonly TextBlock status = Text("");
        private readonly DispatcherTimer statusTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(4) };
        private Border statusCard;
        private readonly TextBlock version = Text("");
        private readonly TextBlock buildTime = Text("");
        private string commandExecutable;
        private string commandScript;
        private TextBlock homeUpdateStatus;
        private TextBlock aboutUpdateStatus;
        private Button homeUpdateButton;
        private Button aboutCheckUpdateButton;
        private readonly TextBlock watchStatus = Hint("正在读取监视状态…");
        private CheckBox watchShowChainCheck;
        private bool updateAvailable;
        private WatchLogView watchLogView;
        private StackPanel commandReferencePanel;
        private Button commandReferenceToggle;
        private CheckBox nestedAutoCheck;
        private CheckBox nestedMuiltField;
        private bool nestedSyncUpdating;
        private CheckBox delSourceField;
        private CheckBox delWhenHasPassField;
        private CheckBox delIntermediateField;
        private CheckBox deleteMasterToggle;
        private CheckBox keepIntermediateToggle;
        private CheckBox keepOriginalToggle;
        private bool deleteSourceSyncing;
        private readonly DataGrid logTable = new DataGrid();
        private readonly RichTextBox logDetail = new RichTextBox();
        private readonly Run taskDetailText = new Run();
        private readonly TaskTimelineView timelineView = new TaskTimelineView();
        private readonly TextBlock taskTotal = Text("", 13, FontWeights.SemiBold);
        private ToggleButton waterfallTab;
        private ToggleButton textTab;
        private bool detailTextMode;
        private bool detailSwitchUpdating;
        private bool detailUserChoice;
        private readonly Grid logPane = new Grid();
        private readonly StackPanel extractFlowList = new StackPanel();
        private readonly StackPanel previewFlowList = new StackPanel();
        private readonly StackPanel watchFlowList = new StackPanel();
        private TextBlock extractFlowSummary;
        private TextBlock previewFlowSummary;
        private TextBlock watchFlowSummary;
        private string extractFlowRaw = "";
        private string previewFlowRaw = "";
        private string watchFlowRaw = "";
        private readonly RowDefinition detailRow = new RowDefinition();
        private Border detailCard;
        private TextBlock taskEmpty;
        private Button showPassword;
        private Button retryTask;
        private Button pauseTask;
        private Button cancelTask;
        private Button openOutput;
        private Button copyTaskPath;
        private string detailKey;
        private string[] taskOutputs = new string[0];
        private bool taskHasPassword;
        private string logGeneration = "";
        private string[] taskSnapshot = new string[0];
        private bool updatingLogs;
        private string[] searchTerms = new string[0];
        private string parentFolder = "";
        private string installedVersion = "";
        private string taskDetailOriginal = "";
        private bool isUpdatingMenuFields;

        internal string ExitCommand { get; private set; }

        internal SettingsWindow(Action<string[]> send, string initialPage = "")
        {
            this.send = send;
            using (var stream = typeof(SettingsWindow).Assembly.GetManifestResourceStream("SmartZip.ico"))
                brandIcon = new IconBitmapDecoder(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            Title = "SmartZip 设置";
            FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI");
            FontSize = 14;
            UseLayoutRounding = true;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            Rect workArea = SystemParameters.WorkArea;
            DpiScale dpi = VisualTreeHelper.GetDpi(this);
            MinWidth = Math.Min(700, workArea.Width);
            MinHeight = Math.Min(420, workArea.Height);
            Width = Math.Min(1496 / dpi.DpiScaleX, workArea.Width);
            Height = Math.Min(1076 / dpi.DpiScaleY, workArea.Height);
            SetResourceReference(BackgroundProperty, "Canvas");
            SetResourceReference(ForegroundProperty, "Ink");
            ExitCommand = "close";
            WindowStyle = WindowStyle.None;
            WindowChrome.SetWindowChrome(this, new WindowChrome {
                CaptionHeight = 46, GlassFrameThickness = new Thickness(1),
                ResizeBorderThickness = SystemParameters.WindowResizeBorderThickness,
                UseAeroCaptionButtons = false, CornerRadius = new CornerRadius(8)
            });

            var shell = new Grid();
            shell.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(194) });
            shell.ColumnDefinitions.Add(new ColumnDefinition());
            shell.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            shell.RowDefinitions.Add(new RowDefinition());
            Content = shell;

            var rightPane = new Grid();
            rightPane.RowDefinitions.Add(new RowDefinition());
            rightPane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetColumn(rightPane, 1);
            Grid.SetRow(rightPane, 1);
            body.IsEnabled = false;
            var content = new DockPanel();
            status.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            statusCard = Card(status);
            statusCard.Padding = new Thickness(10, 7, 10, 7);
            statusCard.Margin = new Thickness(20, 3, 21, 6);
            statusCard.MaxWidth = 1040;
            statusCard.Visibility = Visibility.Collapsed;
            statusTimer.Tick += (sender, args) => SetStatus("");
            AutomationProperties.SetName(statusCard, "操作状态");
            DockPanel.SetDock(statusCard, Dock.Top);
            content.Children.Add(statusCard);
            content.Children.Add(pageHost);
            body.Children.Add(content);
            rightPane.Children.Add(body);

            var pin = new ToggleButton {
                Content = "窗口置顶", HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, 21, 12),
                Style = (Style)Application.Current.FindResource("PinButton")
            };
            // At fractional DPI layout rounding can make the button 1px narrower than its template,
            // clipping the right border. Opt this corner button out so its stroke stays inside.
            if (Math.Abs(dpi.DpiScaleX - 1) > 0.01 || Math.Abs(dpi.DpiScaleY - 1) > 0.01)
                pin.UseLayoutRounding = false;
            pin.SetBinding(ToggleButton.IsCheckedProperty, new Binding("Topmost") { Source = this, Mode = BindingMode.TwoWay });
            Grid.SetRow(pin, 1);
            rightPane.Children.Add(pin);
            shell.Children.Add(rightPane);

            compactMode = new CheckBox { Style = (Style)Application.Current.FindResource("ToggleSwitch") };
            var hideDescriptions = new DataTrigger { Binding = new Binding("IsChecked") { Source = compactMode }, Value = true };
            hideDescriptions.Setters.Add(new Setter(VisibilityProperty, Visibility.Collapsed));
            settingDescriptionStyle.Triggers.Add(hideDescriptions);
            SetToggleLabel(compactMode, "简洁模式", "收起设置项下方的说明。把鼠标停在名称上可查看说明。");
            fields.Add("compactSettings", compactMode);

            BuildPages();
            pages.Insert(0, new SettingsPage("主页", "", "\uE80F", BuildHome()));
            InitializeAppearance();
            InitializeLanguageField();
            AddNavigation(shell);
            if (NormalizeSettingsPageKey(initialPage) != "")
                NavigateToPage(initialPage);
            AddTitleBar(shell);
            ConfigureAutoSave();
            InitializeLocalization();

            windowOutline.Style = (Style)Application.Current.FindResource("WindowOutline");
            Grid.SetRowSpan(windowOutline, shell.RowDefinitions.Count);
            Grid.SetColumnSpan(windowOutline, shell.ColumnDefinitions.Count);
            Panel.SetZIndex(windowOutline, 1);
            shell.Children.Add(windowOutline);
            SourceInitialized += (sender, args) => ConfigureNativeFrame();
            // 提前建句柄并把 DWM 明暗/Mica/圆角写进窗口：第一次可见前就是目标主题，
            // 不会先按默认深色合成一帧。首帧保持主题不透明底色，确认 Mica 后再转透明。
            SettingsBackdrop.Prepare(this);

            AllowDrop = true;
            PreviewDragOver += (sender, args) =>
            {
                args.Effects = body.IsEnabled && args.Data.GetDataPresent(DataFormats.FileDrop)
                    ? DragDropEffects.Copy : DragDropEffects.None;
                args.Handled = true;
            };
            PreviewDrop += (sender, args) =>
            {
                if (body.IsEnabled && args.Data.GetDataPresent(DataFormats.FileDrop))
                    SendAfterSaving(new[] { "drop" }.Concat((string[])args.Data.GetData(DataFormats.FileDrop)).ToArray());
                args.Handled = true;
            };
            KeyDown += (sender, args) =>
            {
                if (args.Key == Key.Escape)
                    Close();
            };
        }

        private bool micaEnabled;

        private void ConfigureNativeFrame()
        {
            windowHandle = new WindowInteropHelper(this).Handle;
            try
            {
                windowSource = HwndSource.FromHwnd(windowHandle);
                if (windowSource != null)
                    windowSource.AddHook(SettingsWndProc);
            }
            catch
            {
            }
            // Enable 会在确认 DWM 已经合成出 Mica 之后再把背景换成透明；
            // 在那之前保持主题不透明底色，第一次可见的帧不会闪黑。
            micaEnabled = SettingsBackdrop.Enable(this);
            if (!micaEnabled)
                SetResourceReference(BackgroundProperty, "Canvas");
            ApplyAppearanceChrome();
        }

        // 让标题栏/Mica/系统边框跟随外观：Mica 的明暗由窗口的 immersive dark mode 决定，
        // 自定义边框颜色要按当前主题重新算一次。背景是否转透明由 SettingsBackdrop 在
        // 确认 Mica 生效后统一处理，这里不要抢着设成透明，否则会先露出黑色玻璃区域。
        private void ApplyAppearanceChrome()
        {
            if (windowHandle == IntPtr.Zero)
                return;
            SettingsBackdrop.SetDark(this);
            if (!micaEnabled)
                SetResourceReference(BackgroundProperty, "Canvas");
            UpdateNativeBorder();
        }

        protected override void OnPropertyChanged(DependencyPropertyChangedEventArgs args)
        {
            base.OnPropertyChanged(args);
            if (args.Property == TopmostProperty && windowHandle != IntPtr.Zero)
                UpdateNativeBorder();
        }

        private void UpdateNativeBorder()
        {
            var color = SettingsTheme.ColorOf(this, Topmost ? "PinAccent" : "WindowFrame");
            windowOutline.Tag = SettingsBackdrop.SetBorderColor(this, color);
        }

        private void BuildPages()
        {
            nestedAutoCheck = (CheckBox)Check("nesting", "自动解压嵌套压缩包",
                "解出的单项为压缩包时继续解压；结果为文件夹时，继续解压该文件夹顶层的压缩包（保留子文件夹内的压缩包）。成功后将展开的内层单卷压缩包移入回收站。关闭后仅解压外层压缩包。");
            nestedMuiltField = new CheckBox { Visibility = Visibility.Collapsed };
            fields.Add("nestingMuilt", nestedMuiltField);
            nestedAutoCheck.Checked += (sender, args) => SyncNestedMuiltFromToggle();
            nestedAutoCheck.Unchecked += (sender, args) => SyncNestedMuiltFromToggle();
            var copyToToggle = (CheckBox)Check("copyTo", "自动复制解压结果",
                "将解压产物复制到指定的目标文件夹。关闭后下列从属选项将禁用；点击本行可展开或收起。");
            var copyToDirRow = PathField("copyToDir", "复制目标文件夹",
                "目标文件夹不存在时自动创建。可使用 %SmartZipDir% 表示 SmartZip 所在目录。", Folder);
            var delAfterCopyToggle = (CheckBox)Check("delAfterCopy", "复制成功后删除原解压结果",
                "复制成功后，删除本次在解压位置生成的产物，仅保留目标位置的副本。原始压缩包是否删除由「常规」页的对应选项决定。复制失败、取消或跳过时保留解压结果。");
            var copyCancelCleanupToggle = (CheckBox)Check("copyCancelCleanup", "取消时回滚复制",
                "复制被取消时，清理本次已写入目标位置的文件及新建文件夹。复制过程中已覆盖的旧文件无法恢复。");
            BindToggleToChildren(copyToToggle, copyToDirRow, delAfterCopyToggle, copyCancelCleanupToggle);
            var copyCard = CollapsibleSettingCard(copyToToggle,
                new FrameworkElement[] { copyToDirRow, delAfterCopyToggle, copyCancelCleanupToggle },
                "自动复制设置", "展开或收起自动复制设置");
            var delSourceField = new CheckBox { Visibility = Visibility.Collapsed };
            this.delSourceField = delSourceField;
            fields.Add("delSource", delSourceField);
            var delWhenHasPassField = new CheckBox { Visibility = Visibility.Collapsed };
            this.delWhenHasPassField = delWhenHasPassField;
            fields.Add("delWhenHasPass", delWhenHasPassField);
            var delIntermediateField = new CheckBox { Visibility = Visibility.Collapsed };
            this.delIntermediateField = delIntermediateField;
            fields.Add("delIntermediate", delIntermediateField);
            var deleteSourceCard = DeleteSourceCard();
            AddPage("常规", "解压设置", "\uE713",
                Section("界面语言",
                    new StackPanel { Margin = new Thickness(0, 2, 0, 0), Children = { LanguageSwitchRow() } }),
                Section("前置处理",
                    Check("partSkip", "仅解压首个分卷",
                        "自动跳过已识别出的第二卷及后续分卷（例如「资料.part2.rar」）。请将全部分卷置于同一文件夹，并从第一卷开始。"),
                    Check("extractPrecheck", "解压前检查磁盘空间",
                        "对 20 MB 以上的压缩包，解压前读取包内文件总大小，估算目标盘与临时盘的剩余空间；嵌套压缩包的后续层仍会占用空间，此项检查无法完整预估。空间不足时提示；同名项将自动编号。")),
                Section("解压过程",
                    nestedAutoCheck,
                    Check("embeddedAuto", "自动识别压缩包格式（忽略扩展名）",
                        "开启后，右键「智能解压」、拖入和命令行 x 按文件内容识别 ZIP、RAR、7z，不依赖扩展名；扩展名改为 MP4、PDF、自定义后缀或没有扩展名的文件仍可解压。关闭后不再扫描文件内容，普通文件不会自动作为压缩包处理；已知压缩后缀、分卷及命令行 --as-ext 仍可用。"),
                    Check("watchInProgressMark", "后缀标记解压中文件",
                        "开启后，下载监视自动解压时把当前正在解压的源文件或嵌套层临时改名为「原名.解压中」，结束后恢复原名；分卷成员不改名。关闭后解压过程不修改文件名（右键「智能解压」和命令行解压本来就不会添加此后缀）。默认开启。"),
                    Number("successPercent", "解压不完整判定阈值（%）", 100,
                        "当 7-Zip 返回非零退出码且任务未取消时，若已解出总大小达到原包大小的该百分比，仍判定为成功；结果大小不小于原包时同样判定成功。"),
                    Number("hideRunSize", "隐藏进度窗口的大小阈值（MB）", 3600,
                        "源压缩包小于该阈值时在后台静默解压；达到或超过时显示解压进度窗口。填 0 时对所有压缩包显示进度。"),
                    Number("parallel", "最大并行任务数", 64,
                        "处理多个压缩包时限制同时运行的任务数。设为 1 时逐个解压；自动模式按 CPU 核数（最多 8）并行，输入 0 可恢复自动。",
                        autoValue: Math.Min(Math.Max(1, Environment.ProcessorCount), 8))),
                SectionCards("后置处理",
                    RowCard(
                        Check("extractToSameNameFolder", "解压到同名文件夹",
                            "例如「资料.zip」解压至新建的「资料」文件夹（含继续解压内层压缩包产生的文件）；已存在同名文件夹时依次使用「资料_1」「资料_2」。"),
                        PathField("targetDir", "解压结果保存位置",
                            "选择用于存放解压结果的文件夹。留空或文件夹不存在时，保存到源压缩包所在目录。", Folder)),
                    deleteSourceCard,
                    RowCard(
                        Check("resultNotify", "任务完成后显示结果摘要",
                            "任务完成后显示解压状态、生成的文件、复制位置和失败原因（手动/右键解压与下载监视的流程展示共用）。下载监视的系统通知请在「监听文件」页通过「解压完成时通知」单独设置。关闭后仍会提示失败及全部跳过的情况。"),
                        Check("openFolderAfter", "解压成功后打开目标文件夹",
                            "至少成功解压一个压缩包后打开对应文件夹：复制成功时打开目标位置，否则打开解压位置。")),
                    copyCard),
                Section("重置设置",
                    Hint("将所有设置与规则恢复为默认值，但保留密码库（已保存的密码、密码库保护、外部密码库位置及密码/字典文件列表）。操作前自动备份当前配置。"),
                    ButtonRow(Button("重置所有设置", ResetAllSettings, "将整个软件的所有设置和规则恢复为默认值，保留密码库"))));
            var previewAutoToggle = (CheckBox)Check("previewAutoProbe", "后台自动展开嵌套/内藏压缩包",
                "开启后，预览按当前嵌套/自动识别设置逐步在后台展开内层及内藏压缩包；关闭后仅显示当前目录，可按需点击「预览内层」手动展开。关闭时下列从属设置将禁用；点击本行可展开或收起。");
            var previewMaxNestedRow = Number("previewMaxNested", "自动展开压缩包上限", 9999,
                "限制单次预览自动展开的内层/内藏压缩包数量，避免大型嵌套包影响预览性能。");
            var previewMaxCandidatesRow = Number("previewMaxProbeCandidates", "单轮候选检查上限", 9999,
                "限制单轮探测检查的候选文件/条目数量，避免超大目录长时间扫描。");
            var previewMaxEmbeddedRow = Number("previewMaxEmbeddedProbes", "内藏探测次数上限", 9999,
                "限制一次预览最多做多少次内藏压缩包签名探测；0 表示不限制。");
            var previewMaxProbeMBRow = Number("previewMaxProbeMB", "单候选文件大小上限（MB）", 102400,
                "候选文件超过该体积（MB）时不再自动解出或切片探测。");
            var previewPasswordBudgetRow = Number("previewPasswordBudgetSec", "内层密码自动尝试超时（秒）", 600,
                "内层压缩包自动尝试密码库候选的总时长上限；超时后停止自动尝试，并保留手动输入入口。");
            var previewPageSizeRow = Number("previewPageSize", "预览分页加载条目数", 10000,
                "预览目录每次分页加载显示的条目数。");
            var previewMaxTreeCacheRow = Number("previewMaxTreeCacheNodes", "预览树缓存节点上限", 100000,
                "预览展开树超过该节点数时不再写入树缓存，避免大型目录占用过多缓存空间。");
            BindToggleToChildren(previewAutoToggle, previewMaxNestedRow, previewMaxCandidatesRow, previewMaxEmbeddedRow,
                previewMaxProbeMBRow, previewPasswordBudgetRow, previewPageSizeRow, previewMaxTreeCacheRow);
            var previewCard = CollapsibleSettingCard(previewAutoToggle,
                new FrameworkElement[] { previewMaxNestedRow, previewMaxCandidatesRow, previewMaxEmbeddedRow,
                    previewMaxProbeMBRow, previewPasswordBudgetRow, previewPageSizeRow, previewMaxTreeCacheRow },
                "预览自动探测设置", "展开或收起预览自动探测设置");
            previewCard.Margin = new Thickness(0, 0, 0, 13);
            var previewCacheToggle = (CheckBox)Check("previewCache", "缓存压缩包结构",
                "再次预览同一文件时，直接复用目录及后台展开的内层/内藏结构，无需重新解出、切片或扫描内藏签名。源压缩包变化，或改名/排除/嵌套/同名文件夹设置、自动识别开关变化后缓存自动失效。关闭后下列缓存上限设置将禁用；点击本行可展开或收起。");
            var previewCacheMaxMBRow = Number("previewCacheMaxMB", "缓存占用上限（MB）", 10240,
                "超过上限时按最近使用时间清理旧缓存。填 0 表示不限制。");
            var previewCacheMaxDaysRow = Number("previewCacheMaxDays", "缓存保留期限（天）", 3650,
                "超过天数的缓存会被清理。填 0 表示不限制。");
            var previewCacheMaxFilesRow = Number("previewCacheMaxFiles", "缓存压缩包数量上限", 5000,
                "超过数量时按最近使用时间清理旧缓存。填 0 表示不限制。");
            BindToggleToChildren(previewCacheToggle, previewCacheMaxMBRow, previewCacheMaxDaysRow, previewCacheMaxFilesRow);
            var previewCacheCard = CollapsibleSettingCard(previewCacheToggle,
                new FrameworkElement[] { previewCacheMaxMBRow, previewCacheMaxDaysRow, previewCacheMaxFilesRow },
                "压缩包结构缓存设置", "展开或收起压缩包结构缓存设置");
            previewCacheCard.Margin = new Thickness(0, 0, 0, 13);
            AddPage("预览与缓存", "解压设置", "\uE8A1",
                SectionCards("后台自动探测", previewCard),
                SectionCards("压缩包结构缓存", previewCacheCard),
                Section("缓存维护",
                    ButtonRow(Button("打开缓存文件夹", () => Send("open-cache")),
                        Button("清理预览缓存", () => SendAfterSaving("clear-cache")))));

            passwordPage = Page("密码库", BuildPasswordLibrary());
            pages.Add(new SettingsPage("密码库", "解压设置", "\uE72E", passwordPage));
            AddPage("压缩设置", "压缩", "\uE7B8",
                Section("默认压缩设置",
                    Combo("compressFormat", "压缩格式", "右键「创建压缩包」及命令行 a 使用的默认格式。zip 兼容性最佳，7z 压缩率更高，tar 仅打包不压缩。", "zip", "7z", "tar"),
                    Number("compressLevel", "压缩级别（0-9）", 9, "0 仅打包不压缩；9 压缩率最高，速度较慢。"),
                    Combo("compressMethod", "压缩算法（仅 7z）", "7z 格式的压缩算法。zstd、brotli、lz4 由内置 7-Zip ZS 提供，速度通常快于 lzma2。", "lzma2", "zstd", "brotli", "lz4", "lz5"),
                    TextField("compressPassword", "默认密码", "留空表示不加密。密码以明文保存在 SmartZip.ini；zip 使用 AES-256 加密，7z 可同时加密文件名。"),
                    Check("compressHeader", "加密文件名（仅 7z）", "开启后同时加密压缩包内的文件名，需输入密码才能查看目录。"),
                    TextField("compressVolume", "分卷大小", "例如 100m、1g；留空表示不分卷，生成文件名类似 资料.zip.001。"),
                    Check("compressSolid", "固实压缩（仅 7z）", "将多个文件作为连续数据块压缩，体积通常更小，但修改单个文件需重新压缩整个包。"),
                    Number("compressThreads", "线程数", 64, "自动由 7-Zip 按 CPU 线程数决定；通常无需修改。输入 0 可恢复自动。",
                        autoValue: Math.Max(1, Environment.ProcessorCount)),
                    Check("compressDeleteSource", "压缩成功后删除源文件", "使用 7-Zip 的 -sdel 参数直接删除源文件，不进入回收站。请确认后开启。")),
                RuleSection("压缩排除规则",
                    RuleList("compressExclude", "通配符排除规则", "每行一个，例如 *.tmp、Thumbs.db、node_modules。压缩时跳过匹配的文件或文件夹。", collapseLongList: true)),
                Hint("以下设置适用于右键「创建压缩包」与命令行 a；命令行参数（--password、--volume 等）可临时覆盖。"),
                RuleSection("压缩格式",
                    RuleList("ext", "常见压缩文件扩展名", "将这些扩展名纳入压缩包识别范围，用于打开或解压。例如 ZIP 填写「zip」，省略开头的点。", collapseLongList: true),
                    RuleList("extExp", "正则表达式识别扩展名", "用一条规则识别多个扩展名。匹配的是最后一个点之后的部分，例如 ^\\d+$ 可匹配「001」和「002」。", collapseLongList: true),
                    RuleList("extForOpen", "补充 7-Zip 可打开的扩展名", "使「用 7-Zip 打开」可直接打开这些格式，例如「iso」或「apk」；此列表仅影响打开操作。", collapseLongList: true)));

            AddPage("排除与重命名", "文件处理", "\uE8B7",
                RuleSection("排除与删除",
                    RuleList("excludeExt", "按扩展名排除文件", "解压时跳过压缩包内指定扩展名的文件。例如输入「tmp」可跳过各层目录下的 .tmp 文件；填写时省略开头的点。", collapseLongList: true),
                    RuleList("excludeName", "按名称关键词排除文件", "解压时跳过压缩包内名称包含指定关键词的条目。例如输入「广告」可跳过名为「广告.txt」的文件。", collapseLongList: true),
                    RuleList("deleteExp", "按正则规则删除解压结果", "在重命名之前，用正则表达式匹配已解出的文件或文件夹名称，匹配项会移入回收站。例如 ^广告\\.txt$ 只匹配「广告.txt」。", collapseLongList: true)),
                RuleSection("重命名",
                    RuleList("renameExt", "替换文件扩展名", "全部嵌套解压完成后，对最终产物文件按最长后缀匹配改名，例如「mp+3」→「mp3」；改成压缩格式前会检查文件内容。", true, true),
                    RuleList("renameName", "替换名称中的指定文本", "全部嵌套解压完成后，对最终产物文件或文件夹名称查找并替换指定文本，匹配范围包含扩展名；替换内容留空时移除匹配文本。", true, true),
                    RuleList("renameExp", "正则表达式重命名", "全部嵌套解压完成后，在普通文本替换之后，使用正则表达式匹配最终产物名称并替换。例如将 ^旧版- 替换为「新版-」。", true, true)));
            var bsdtarToggle = (CheckBox)Check("bsdtarFallback", "bsdtar 备用解压",
                "7-Zip 解压失败时，使用 bsdtar 尝试解压其支持的格式；遇到加密 RAR 时跳过此工具。");
            var bsdtarRow = PathField("bsdtarExe", "bsdtar 路径",
                "可填写 tar.exe 的完整路径或其所在文件夹，支持 %SmartZipDir%、%SystemRoot% 等环境变量。未填写或指定程序不存在时，依次查找 SmartZip 随附的 tar.exe 和 Windows 自带的 tar.exe。", Executable);
            var winrarToggle = (CheckBox)Check("winrarFallback", "WinRAR / UnRAR 备用解压",
                "7-Zip 失败且 bsdtar 未启用或未能解压时，尝试使用本机可用的 WinRAR 或 UnRAR（例如处理加密 RAR）。");
            var winrarRow = PathField("winrarDir", "WinRAR 安装位置",
                "可填写 WinRAR.exe 的路径或程序所在文件夹；留空时自动在常见安装位置查找 WinRAR 和 UnRAR。", Executable, Folder);
            var mojibakeToggle = (CheckBox)Check("mojibakeFix", "自动修复疑似乱码的文件名",
                "解压后若发现文件名疑似乱码，先按编码还原文件名，确认后直接重命名；无法判断时调用日文乱码修复工具，并跳过本次自动复制。");
            var mojibakeRow = PathField("mojibakeExe", "乱码修复工具路径",
                "可选择修复程序，或包含「日文乱码处理软件.exe」的文件夹；留空时使用 SmartZip 随附的程序。", Executable, Folder);
            BindToggleToChildren(bsdtarToggle, bsdtarRow);
            BindToggleToChildren(winrarToggle, winrarRow);
            BindToggleToChildren(mojibakeToggle, mojibakeRow);
            AddPage("解压工具", "解压设置", "\uE90F",
                Section("主程序",
                    PathField("zipDir", "7-Zip 安装文件夹",
                        "填写包含 7-Zip 程序的文件夹。默认使用 SmartZip 随附的 7-Zip；%SmartZipDir% 表示 SmartZip 所在目录。", Folder)),
                SectionCards("备用解压工具",
                    CollapsibleSettingCard(bsdtarToggle, bsdtarRow, "bsdtar 路径设置", "展开或收起 bsdtar 路径"),
                    CollapsibleSettingCard(winrarToggle, winrarRow, "WinRAR 安装位置设置", "展开或收起 WinRAR 安装位置")),
                SectionCards("乱码处理",
                    CollapsibleSettingCard(mojibakeToggle, mojibakeRow, "乱码修复工具路径设置", "展开或收起乱码修复工具路径")));
            var watchEnabledToggle = (CheckBox)Check("watchEnabled", "启用下载目录监视",
                "开启并保存后立即在后台运行，登录 Windows 时自动启动；关闭后立即停止，下列从属设置将禁用。");
            var watchFoldersControl = WatchFoldersField("可添加多个已存在的文件夹。本地文件夹使用目录变更通知实时监视，UNC/网络路径自动降级为轮询；解压结果输出到对应文件夹。忽略空条目，重复路径仅保留一条。");
            var watchAutoToggle = (CheckBox)Check("watchAuto", "自动解压新下载的压缩包",
                "关闭时仅提示「可以解压」，由用户决定是否立即解压。开启后按与右键「智能解压」相同的流程处理：自动改名避免冲突、尝试密码库/密码文件/字典文件、按常规页设置处理嵌套与分卷，并记录结果和原因。");
            watchShowChainCheck = (CheckBox)Check("watchShowChain", "显示嵌套解压链路与进度",
                "开启后，下载监视自动解压嵌套压缩包时，在监视状态行、托盘提示、监视记录详情和完成通知摘要中显示当前解压层及关联链路（例如 a.rar → b.rar → c.rar）；中间层不单独弹出通知。关闭后不显示附加链路与进度信息，原有通知与行为不变。");
            watchShowChainCheck.Checked += (sender, args) => { if (watchLogView != null) watchLogView.RefreshChainVisibility(); };
            watchShowChainCheck.Unchecked += (sender, args) => { if (watchLogView != null) watchLogView.RefreshChainVisibility(); };
            var watchSilentToggle = (CheckBox)Check("watchSilent", "静默解压（不显示进度/结果窗口）",
                "仅控制解压交互窗口：开启时不显示 7-Zip 进度窗口、密码尝试窗口、密码库解锁/手动密码输入和结果弹窗，仍在后台完成解压并记录结果；加密包自动尝试密码库/密码文件，全部失败仅记录原因，不弹出手动输入提示。系统通知由上方「系统通知」总开关及三个子开关单独控制，不受本开关影响。关闭时按右键「智能解压」的正常流程显示进度、密码提示和结果界面，并继续遵循「任务完成后显示结果摘要」「隐藏进度窗口的大小阈值」「解压成功后打开目标文件夹」等设置。");
            var watchRecursiveToggle = (CheckBox)Check("watchRecursive", "递归检查子文件夹",
                "递归检查所有监视文件夹中新出现的压缩包，实时监视与降级轮询均应用此设置。排除 SmartZip 自身解压产生的文件夹，避免重复解压已完成的内容。");
            var watchIntervalRow = Number("watchInterval", "补充扫描周期（秒）", 3600,
                "本地文件夹通过 Windows 目录变更通知实时监视，新建、改名或写入后立即触发检查；该周期用于低频补充全量扫描，以及 UNC/网络路径或事件通知不可用时的降级轮询。范围 3–3600 秒，默认 15 秒。");
            var watchStableRow = Number("watchStable", "文件稳定等待时间（秒）", 3600,
                "仅当文件大小和修改时间持续不变超过该时间后才处理，避免解压仍在下载的文件。范围 3–3600 秒，默认 15 秒，应用于所有监视文件夹。");
            var notifyMaster = (CheckBox)Check("watchNotifyEnabled", "系统通知",
                "下载监视系统通知主开关。关闭后不发送任何下载监视系统通知；开启后可展开下方开关，分别控制启动、开始解压与完成通知。");
            var notifyStartup = (CheckBox)Check("watchNotifyStartup", "下载监视启动时通知",
                "开启后，下载监视在后台启动时显示系统通知「下载监视已启动」；关闭后不显示启动通知，不影响开始解压和完成通知。");
            var notifyStart = (CheckBox)Check("watchNotifyExtractStart", "开始解压时通知",
                "开启后，下载监视每次自动解压压缩包时显示系统通知「开始解压：文件名」。此通知由本开关单独控制，即使开启静默解压也会显示。");
            var notifyDone = (CheckBox)Check("watchNotifyExtractDone", "解压完成时通知",
                "开启后，下载监视自动解压结束时显示系统通知「解压完成：文件名」及成功/失败摘要，失败时简要提示原因；若本次解压后还需自动复制，复制完成后会另行显示「复制完成：文件名」通知，如实提示成功、失败、取消或跳过原因（两条通知分别显示，不合并）。此通知仅由本开关控制，与常规页的「任务完成后显示结果摘要」弹窗相互独立：手动/右键解压及流程展示模式的摘要弹窗仍由「任务完成后显示结果摘要」控制。");
            var notifyCard = CollapsibleSettingCard(notifyMaster,
                new FrameworkElement[] { notifyStartup, notifyStart, notifyDone },
                "系统通知设置", "展开或收起系统通知设置");
            notifyCard.Margin = new Thickness(0, 0, 0, 13);
            Action syncWatchDependent = () =>
            {
                bool watchOn = watchEnabledToggle.IsChecked == true;
                foreach (var el in new FrameworkElement[] { watchFoldersControl, watchAutoToggle, watchShowChainCheck, watchSilentToggle, watchRecursiveToggle, watchIntervalRow, watchStableRow })
                {
                    el.IsEnabled = watchOn;
                    el.Opacity = watchOn ? 1.0 : 0.45;
                }
                notifyCard.IsEnabled = watchOn;
                notifyCard.Opacity = watchOn ? 1.0 : 0.45;
                notifyMaster.IsEnabled = watchOn;
                bool enabled = watchOn && notifyMaster.IsChecked == true;
                foreach (var sub in new[] { notifyStartup, notifyStart, notifyDone })
                {
                    sub.IsEnabled = enabled;
                    sub.Opacity = (watchOn && !enabled) ? 0.45 : 1.0;
                }
            };
            watchEnabledToggle.Checked += (sender, args) => syncWatchDependent();
            watchEnabledToggle.Unchecked += (sender, args) => syncWatchDependent();
            notifyMaster.Checked += (sender, args) => syncWatchDependent();
            notifyMaster.Unchecked += (sender, args) => syncWatchDependent();
            syncWatchDependent();
            AddPage("监听文件", "文件处理", "\uE896",
                Section("监视下载文件夹",
                    watchEnabledToggle,
                    watchFoldersControl,
                    watchAutoToggle,
                    watchShowChainCheck,
                    watchStatus),
                notifyCard,
                Section("静默与扫描",
                    watchSilentToggle,
                    watchRecursiveToggle,
                    watchIntervalRow,
                    watchStableRow),
                WatchRecordsSection());
            taskPage = new SettingsPage(TaskPageTitle, "任务日志", "\uE9D5", Page(TaskPageTitle, BuildTasks()));
            pages.Add(taskPage);
            pages.Add(new SettingsPage("流水线", "任务日志", "\uE7B8", Page("流水线", BuildPipelineTabs())));

            AddPage("关联", "资源管理器", "\uE71B",
                MenuSection("context", "右键菜单", "选择要显示在资源管理器 SmartZip 子菜单中的命令，点击下方按钮应用。关闭某项再应用，即可从子菜单中移除对应命令。"),
                MenuSection("sendto", "发送到菜单", "选择要显示在资源管理器「发送到」子菜单中的命令，点击下方按钮应用。关闭某项再应用，即可移除对应快捷方式。"),
                ClassicMenuSection());
            AddPage("自定义", "资源管理器", "\uE70F",
                Section("图标和参数",
                    PathField("icon", "右键菜单图标",
                        "选择 .ico 文件或带图标的程序，应用右键菜单设置后生效。可用 %SmartZipDir% 指代 SmartZip 所在文件夹。", IconFile),
                    TextField("openAdd", "用 7-Zip 打开普通文件时的打包参数",
                        "使用「用 7-Zip 打开」处理普通文件或文件夹时，会先按这组参数打包。开头是新压缩包的扩展名，请保留紧随其后的双引号。")),
                Section("菜单名称",
                    SettingDescription("已注册的菜单项改名时，先到「关联」页关闭对应开关并应用，再修改名称。改名后重新开启并应用。"),
                    TextField("openZipName", "「用 7-Zip 打开」的菜单名称", "用于在 7-Zip 中打开压缩包。选中普通文件或文件夹时，先创建压缩包。"),
                    TextField("unZipName", "「智能解压」的菜单名称", "用于按 SmartZip 当前设置解压选中的压缩包。"),
                    TextField("unZipToName", "「解压到…」的菜单名称", "用于先选择目标文件夹，再把选中的压缩包解压到那里。"),
                    TextField("unZipHereName", "「解压到当前位置」的菜单名称", "用于直接解压到压缩包所在文件夹，不再新建同名子文件夹。"),
                    TextField("checkZipName", "「检查压缩包」的菜单名称", "用于检查压缩包的完整性和分卷，缺卷时在结果里列出缺失的文件名。"),
                    TextField("addZipName", "「创建压缩包」的菜单名称", "用于把选中的文件或文件夹打包。"),
                    TextField("unZipCPName", "「指定文件名编码解压」的菜单名称", "用于先选择文件名编码再解压。"),
                    TextField("panelName", "「打开 SmartZip 设置」的菜单名称", "用于打开此设置窗口。"),
                    TextField("previewName", "「解压前预览」的菜单名称", "用于查看预计解压结构。")));

            var aboutLinks = new WrapPanel { Margin = new Thickness(0, 4, 0, 0) };
            aboutLinks.Children.Add(AboutIconButton("\uE774", "GitHub 项目", "打开 GitHub 项目主页", "github", true));
            aboutLinks.Children.Add(AboutIconButton("\uE735", "Star 收藏", "在 GitHub 上 Star 收藏 SmartZip", "github"));
            aboutUpdateStatus = Hint("尚未检查更新");
            aboutCheckUpdateButton = Button("检查更新", () => Send("check-update"));
            var rollbackUpdateButton = Button("回滚到上一版本", () => Send("rollback-update"),
                "把程序文件恢复到最近一次自动更新前的备份并重新启动。更新失败或新版本有问题时使用；没有备份时会提示。");
            pages.Add(new SettingsPage("新增内容", "", "\uE789", ScrollablePage("新增内容", releaseNotes), true));
            commandReferencePanel = BuildCommandReferenceContent();
            commandReferenceToggle = Button("展开命令行参考", ToggleCommandReference,
                "在关于页展开或收起完整命令行参数、示例与 AI Agent 调用指南");
            pages.Add(new SettingsPage("关于", "", "\uE946", ScrollablePage("关于",
                Section("版本", version, buildTime, aboutLinks),
                Section("更新",
                    Check("autoUpdate", "打开设置时自动检查更新",
                        "打开 SmartZip 设置时查询 GitHub 上的最新版本。发现新版本后可在主页选择是否安装。"),
                    aboutUpdateStatus, ButtonRow(aboutCheckUpdateButton, rollbackUpdateButton)),
                Section("命令行参考",
                    Hint("完整命令行参数、示例和供 AI Agent 使用的调用指南，点击下方按钮展开。"),
                    ButtonRow(commandReferenceToggle)),
                commandReferencePanel), true));
        }

        private static readonly Tuple<string, string>[] ExtractionCommands = {
            Tuple.Create("沿用当前设置解压", @"x ""C:\docs\sample.zip"""),
            Tuple.Create("无头解压并写结果 JSON", @"x --notify=off --open-folder=off --mojibake=off --output=source --layout=archive-name ""--result=D:\Output\x.json"" ""C:\docs\sample.zip"""),
            Tuple.Create("继续解压内层压缩包", @"x --nested=all --folder=on ""C:\docs\outer.zip"""),
            Tuple.Create("临时按 ZIP 后缀解压", @"x --as-ext=zip --source=keep ""C:\docs\download.mp4"""),
            Tuple.Create("恢复内层压缩包后缀并继续解压", @"x --rename-ext=mp+3:zip --nested=all ""C:\docs\outer.zip"""),
            Tuple.Create("指定目标目录和文件名编码", @"x ""--output=C:\Output Files"" --code-page=932 ""C:\docs\sample.zip"""),
            Tuple.Create("只采用本次排除规则", @"x --rules=off --exclude-ext=tmp --exclude-name=广告 ""C:\docs\sample.zip"""),
        };

        private static readonly Tuple<string, string>[] DestinationCommands = {
            Tuple.Create("在原包旁边解压到同名文件夹", @"x --output=source --layout=archive-name ""C:\docs\sample.zip"""),
            Tuple.Create("解压到原包旁边（xhere，无头直解）", @"xhere --notify=off --open-folder=off --mojibake=off ""--result=D:\Output\xhere.json"" ""C:\docs\sample.zip"""),
            Tuple.Create("用原文件全名（含后缀）建文件夹", @"x --layout=archive-file-name ""--output=D:\Output"" ""C:\docs\sample.zip"""),
            Tuple.Create("指定结果文件夹名称", @"x ""--folder-name=整理结果"" ""--output=D:\Output"" ""C:\docs\sample.zip"""),
            Tuple.Create("直接放进目标目录", @"x --layout=direct ""--output=D:\Output"" ""C:\docs\sample.zip"""),
            Tuple.Create("指定复制去向并保留解压结果", @"x ""--copy-to=D:\Backup"" --copy-source=keep ""C:\docs\sample.zip""")
        };

        private static readonly Tuple<string, string>[] ReadOnlyCommands = {
            Tuple.Create("查询版本与环境信息（info，无头）", @"info"),
            Tuple.Create("查询版本与环境信息并写入 JSON", @"info ""--result=D:\Output\info.json"""),
            Tuple.Create("查看分卷归一计划（plan，不压缩/不解压）", @"plan ""--result=D:\Output\plan.json"" ""C:\docs\sample.zip.001"" ""C:\docs\sample.zip.002"""),
            Tuple.Create("列出压缩包目录（list，只读、可限制条数）", @"list --limit=200 ""--result=D:\Output\list.json"" ""C:\docs\sample.zip"""),
            Tuple.Create("用本次密码读取加密包目录", @"list ""--password=示例密码"" ""C:\资料\加密.7z"""),
            Tuple.Create("检查完整性和分卷（结果含 checks）", @"t --notify=off ""--result=D:\Output\check.json"" ""C:\资料\待解压.part1.rar"""),
            Tuple.Create("用本次密码静默解压加密包", @"x --notify=off --open-folder=off --mojibake=off ""--password=示例密码"" ""--result=D:\Output\x.json"" ""C:\资料\加密.zip""")
        };

        private static readonly Tuple<string, string>[] DetectCommands = {
            Tuple.Create("检测分卷是否齐全、是否含隐藏压缩包（detect）", @"detect ""C:\docs\sample.zip"" ""C:\资料\待解压.part1.rar"""),
            Tuple.Create("检测并做完整性校验（--verify）", @"detect --verify=on ""--result=D:\Output\detect.json"" ""C:\资料\待解压.part1.rar"""),
            Tuple.Create("检测编码/乱码与嵌套压缩包（--encoding --deep）", @"detect --encoding=on --deep=on ""C:\资料\外层.zip"""),
            Tuple.Create("解压空间与同名项预检（--precheck）", @"detect --precheck=on ""--precheck-dir=D:\Output"" ""C:\docs\sample.zip"""),
            Tuple.Create("用本次密码只读检测加密包（不保存密码）", @"detect --verify=on --encoding=on ""--password=示例密码"" ""C:\资料\加密.7z""")
        };

        private static readonly Tuple<string, string>[] ArchiveCommands = {
            Tuple.Create("独立复制文件或文件夹", @"copy ""--to=D:\Backup"" ""C:\docs\sample"""),
            Tuple.Create("指定压缩包名称和保存目录", @"a --format=zip --name=delivery ""--output=D:\Archive"" ""C:\docs\sample"""),
            Tuple.Create("选择压缩格式和等级", @"a --format=7z --level=7 ""C:\docs\report.txt"" ""C:\docs\images"""),
            Tuple.Create("用 7-Zip 打开（桌面交互）", @"o ""C:\资料\待解压.zip"""),
            Tuple.Create("指定文件名编码解压（桌面交互）", @"xc ""C:\资料\待解压.zip"""),
            Tuple.Create("解压到指定文件夹（桌面交互；无头请用 x --output）", @"xto ""C:\资料\待解压.zip""")
        };

        // 设置页把原来的「继续解压单个内层压缩包」与「继续解压结果文件夹顶层的压缩包」
        // 合并为一个「自动解压嵌套压缩包」开关：切换时同时写入 nesting 与 nestingMuilt，
        // 旧配置两项不一致时按任一开启即为开启统一并写回（CLI --nested 与单独 ini 键仍保留独立含义）。
        private void SyncNestedMuiltFromToggle()
        {
            if (!settingsReady || nestedSyncUpdating || nestedAutoCheck == null || nestedMuiltField == null)
                return;
            nestedSyncUpdating = true;
            try
            {
                nestedMuiltField.IsChecked = nestedAutoCheck.IsChecked;
            }
            finally
            {
                nestedSyncUpdating = false;
            }
        }

        private void NormalizeNestedOptions()
        {
            if (nestedAutoCheck == null || nestedMuiltField == null || nestedSyncUpdating)
                return;
            bool single = nestedAutoCheck.IsChecked == true;
            bool folder = nestedMuiltField.IsChecked == true;
            if (single == folder)
                return;
            bool combined = single || folder;
            nestedSyncUpdating = true;
            try
            {
                nestedAutoCheck.IsChecked = combined;
                nestedMuiltField.IsChecked = combined;
            }
            finally
            {
                nestedSyncUpdating = false;
            }
            ScheduleSave();
        }

        private void ToggleCommandReference()
        {
            if (commandReferencePanel == null || commandReferenceToggle == null)
                return;
            bool expand = commandReferencePanel.Visibility != Visibility.Visible;
            commandReferencePanel.Visibility = expand ? Visibility.Visible : Visibility.Collapsed;
            commandReferenceToggle.Content = expand ? "收起命令行参考" : "展开命令行参考";
            Localization.ApplyTree(commandReferenceToggle);
        }

        private StackPanel BuildCommandReferenceContent()
        {
            var panel = new StackPanel { Visibility = Visibility.Collapsed };
            var copy = Button("复制调用指南", CopyAgentCommands);
            copy.Style = (Style)Application.Current.FindResource("PrimaryButton");
            panel.Children.Add(Section("AI Agent 集成",
                Hint("供 AI Agent 通过本机 PowerShell 调用 SmartZip。指南包含程序路径、命令行参数、无头安全用法、结果 JSON 说明、detect 检测/探测用法和最新 SmartZip-Agent.md 全文。"),
                Hint("只读查询、检测与检查优先用 info / detect / plan / list / t；解压与压缩建议加 --result=尚不存在的 .json 绝对路径（父目录须存在），或加 --notify=off --open-folder=off --mojibake=off 关闭界面行为。"),
                ButtonRow(copy)));
            panel.Children.Add(Section("输出位置与命名", DestinationCommands.Select(CommandExample).ToArray()));
            panel.Children.Add(Section("解压", ExtractionCommands.Select(CommandExample).ToArray()));
            panel.Children.Add(Section("只读查询与检查（无头）",
                new FrameworkElement[] {
                    Hint("info / plan / list 始终无头并把 JSON 输出到 stdout，可再用 --result 同时写文件；t 只校验完整性与分卷、不解压，--result 的 tasks[].checks 逐项给出 path/name/ok/reason/warning/volumes/size。")
                }.Concat(ReadOnlyCommands.Select(CommandExample)).ToArray()));
            panel.Children.Add(Section("检测与探测（无头）",
                new FrameworkElement[] {
                    Hint("detect 按输入路径逐项输出真实格式、改错后缀、分卷组是否齐全/缺失卷/期望卷数、内嵌或隐藏压缩包偏移；可选 --verify=on 完整性校验、--encoding=on 编码/乱码探测、--precheck=on 解压空间预检、--deep=on 列出名称像压缩包的嵌套条目。始终输出 JSON 到 stdout，可加 --result 写文件；不弹窗、不写任务日志、不保存密码。")
                }.Concat(DetectCommands.Select(CommandExample)).ToArray()));
            panel.Children.Add(Section("复制、压缩与打开", ArchiveCommands.Select(CommandExample).ToArray()));
            panel.Children.Add(Section("无头安全与结果 JSON",
                Hint("--result 支持 x、a、copy、t、list、detect、plan、info。使用 --result 后自动静默：不弹进度/密码输入/密码库解锁/结果确认窗，--notify=on 不会解除静默；结果仍是压缩包时按跳过复制记录，受保护且未解锁的密码库会复用已记住凭据，否则以「密码库已锁定，无可用密码」失败。"),
                Hint("结果 JSON 为 UTF-8、version=1；顶层和 tasks[] 的 status 为 ok/partial/failed/skipped/cancelled；产物在 tasks[].outputs / localOutputs / copies，失败与跳过原因在 tasks[].errors / skips；t 含 tasks[].checks，list 含 tasks[].listing.entries；detect 顶层 items[] 每项含 split / embedded，按需附 verify / encoding / nested / precheck，status 可为 ok/partial/failed。退出码：0 全部成功，1 有任务失败/跳过/取消或 detect 有 partial/failed，2 参数或输入错误，3 结果文件写入失败。"),
                Hint("--password=本次密码 可用于 x / xhere / xc / t / list / detect，优先于密码库候选且不写入任务参数存档与结果 JSON（detect 不写任务日志/不更新上次密码）；敏感密码仍建议用密码库。o、preview、xto、未带 --code-page 的 xc 需要桌面交互，不要用于无人值守调用。")));
            panel.Children.Add(Section("串联命令", Hint("给解压、复制、压缩或检查加上 --result=结果文件.json。下一条命令可以从 JSON 的 tasks[].outputs 读取实际产物路径；失败时先看 status 和 tasks[].errors / skips，t 还可逐项看 checks，detect 可先看 items[].status / split / embedded 及 errors。示例路径 C:\\docs、D:\\Output、D:\\Backup、D:\\Archive 请按实际存在目录替换。")));
            return panel;
        }

        private static FrameworkElement CommandExample(Tuple<string, string> command)
        {
            var row = new StackPanel();
            row.Children.Add(Text(command.Item1));
            var example = Hint("SmartZip.exe " + command.Item2);
            example.FontFamily = new FontFamily("Consolas");
            row.Children.Add(example);
            return row;
        }

        private void CopyAgentCommands()
        {
            bool english = Localization.IsEnglish;
            var lines = new List<string> {
                Localization.T("在本机 Windows PowerShell 使用 SmartZip。请将示例文件路径替换为实际路径，并保留路径两侧的双引号。"),
                Localization.T("命令参数只用于本次任务，省略的选项沿用当前设置。无人值守调用请加 --result=尚不存在的 .json 绝对路径（父目录须存在），或使用 --notify=off --open-folder=off --mojibake=off；info / plan / list / detect 始终无头。"),
                Localization.T("解压/检查/列目录/检测可用 --password=本次密码（仅本次优先尝试，不写入任务参数与结果 JSON；detect 不写任务日志/不保存密码）；o、preview、xto、未带 --code-page 的 xc 需要桌面交互，不要用于无人值守调用。"),
                Localization.T("exit code：0 成功；1 有任务失败/跳过/取消（detect 有 partial/failed）；2 参数或输入错误；3 结果文件写入失败。--result JSON 详见下方 SmartZip-Agent.md。"),
                ""
            };
            foreach (var command in DestinationCommands.Concat(ExtractionCommands).Concat(ReadOnlyCommands).Concat(DetectCommands).Concat(ArchiveCommands))
            {
                bool wait = command.Item2.StartsWith("x ", StringComparison.Ordinal) || command.Item2.StartsWith("xhere ", StringComparison.Ordinal)
                    || command.Item2.StartsWith("a ", StringComparison.Ordinal) || command.Item2.StartsWith("copy ", StringComparison.Ordinal)
                    || command.Item2.StartsWith("t ", StringComparison.Ordinal) || command.Item2.StartsWith("list ", StringComparison.Ordinal)
                    || command.Item2.StartsWith("detect ", StringComparison.Ordinal)
                    || command.Item2.StartsWith("plan ", StringComparison.Ordinal) || command.Item2.StartsWith("info", StringComparison.Ordinal);
                string arguments = string.IsNullOrEmpty(commandScript) ? command.Item2 : "\"" + commandScript + "\" " + command.Item2;
                lines.Add(Localization.T(command.Item1));
                lines.Add("Start-Process -FilePath " + PowerShellLiteral(commandExecutable) +
                    " -ArgumentList " + PowerShellLiteral(arguments) + (wait ? " -Wait" : ""));
                lines.Add("");
            }
            try
            {
                string doc = parentFolder + "\\SmartZip-Agent.md";
                if (!System.IO.File.Exists(doc))
                    doc = parentFolder + "\\packaging\\SmartZip-Agent.md";
                if (english)
                {
                    lines.Add(Localization.T("===== SmartZip 命令行参考（英文摘要）====="));
                    lines.Add("");
                    lines.Add(Localization.T("公共无头只读命令：info（环境/版本元数据）、plan（分卷归一计划）、list（列目录，支持 --password/--code-page/--limit）。"));
                    lines.Add(Localization.T("解压/检查/列目录可用 --password=本次密码；t --result 的 tasks[].checks 给出逐项检查结果；list 含 tasks[].listing.entries。"));
                    lines.Add(Localization.T("无头安全：加 --result=尚不存在的 .json 绝对路径（父目录须存在），或 --notify=off --open-folder=off --mojibake=off；不要用 o/preview/xto/未带 --code-page 的 xc。"));
                    lines.Add(Localization.T("detect 检测：每个输入输出真实格式、分卷是否齐全/缺失卷/期望卷数、内嵌/隐藏压缩包偏移，可选 --verify/--encoding/--precheck/--deep；JSON 输出到 stdout 或 --result=<绝对 .json 路径>；退出码 0/1/2/3。"));
                    lines.Add(Localization.T("完整参考见程序目录的 SmartZip-Agent.md（简体中文）。"));
                }
                else if (System.IO.File.Exists(doc))
                {
                    lines.Add("===== SmartZip-Agent.md（完整 AI 命令行参考）=====");
                    lines.Add("");
                    lines.Add(System.IO.File.ReadAllText(doc));
                }
                else
                {
                    lines.Add("===== 完整 AI 命令行参考（内置摘要；未找到 SmartZip-Agent.md）=====");
                    lines.Add("公共无头只读命令：info（环境/版本元数据）、plan（分卷归一计划）、list（列目录，支持 --password/--code-page/--limit）。");
                    lines.Add("解压/检查/列目录可用 --password=本次密码；t --result 的 tasks[].checks 给出逐项检查结果；list 含 tasks[].listing.entries。");
                    lines.Add("无头安全：加 --result=尚不存在的 .json 绝对路径（父目录须存在），或 --notify=off --open-folder=off --mojibake=off；不要用 o/preview/xto/未带 --code-page 的 xc。");
                }
                Clipboard.SetText(string.Join(Environment.NewLine, lines));
                SetStatus("已复制 SmartZip 调用指南。");
            }
            catch (ExternalException)
            {
                SetStatus("剪贴板暂时被占用，请重试。");
            }
            catch (System.IO.IOException)
            {
                SetStatus("读取 SmartZip 调用指南失败。");
            }
        }

        private static string PowerShellLiteral(string value) { return "'" + value.Replace("'", "''") + "'"; }

        private FrameworkElement BuildTasks()
        {
            logPane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            logPane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            logPane.RowDefinitions.Add(detailRow);

            var search = new TextBox { MinWidth = 142 };
            AutomationProperties.SetName(search, "搜索任务");
            search.ToolTip = "按路径、操作、状态或时间搜索。多个关键词以空格分隔。";
            search.TextChanged += (sender, args) =>
            {
                searchTerms = search.Text.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
                if (logTable.ItemsSource != null)
                    CollectionViewSource.GetDefaultView(logTable.ItemsSource).Refresh();
                UpdateTaskEmpty();
            };
            const string limitLabel = "任务历史保留上限";
            const string limitDescription = "最多保留的已结束任务记录数量；超过上限时移除最早记录。";
            var limit = CreateNumber("logMax", 9999, minimum: 1);
            limit.Width = 120;
            AutomationProperties.SetName(limit, limitLabel);
            AutomationProperties.SetHelpText(limit, limitDescription);
            var toolbar = ButtonRow(Button("清除筛选", () => search.Clear()),
                Button("清空历史", () => Send("clear-log")),
                Button("打开日志文件", () => Send("open", "log")));
            foreach (Button button in toolbar.Children)
                button.VerticalAlignment = VerticalAlignment.Top;
            toolbar.Children.Insert(0, LabeledTool(limitLabel, limit, limitDescription));
            toolbar.Children.Insert(1, LabeledTool("搜索", search));
            var toolbarPanel = new StackPanel();
            toolbarPanel.Children.Add(toolbar);
            var limitHint = SettingDescription(limitDescription);
            limitHint.Margin = new Thickness(0, 0, 0, 6);
            toolbarPanel.Children.Add(limitHint);
            logPane.Children.Add(toolbarPanel);

            logTable.AutoGenerateColumns = false;
            logTable.IsReadOnly = true;
            logTable.SelectionMode = DataGridSelectionMode.Single;
            logTable.SelectionUnit = DataGridSelectionUnit.FullRow;
            logTable.HeadersVisibility = DataGridHeadersVisibility.Column;
            logTable.CanUserAddRows = false;
            logTable.CanUserResizeRows = false;
            logTable.Style = (Style)Application.Current.FindResource("LogTable");
            logTable.Columns.Add(new DataGridTextColumn {
                Header = "时间", Binding = new Binding("Time"), Width = DataGridLength.Auto, MinWidth = 150,
                ElementStyle = (Style)Application.Current.FindResource("LogTimeText")
            });
            logTable.Columns.Add(new DataGridTextColumn {
                Header = "输入", Binding = new Binding("File"), Width = new DataGridLength(1, DataGridLengthUnitType.Star), MinWidth = 90,
                ElementStyle = (Style)Application.Current.FindResource("LogFileText")
            });
            logTable.Columns.Add(new DataGridTextColumn {
                Header = "操作", Binding = new Binding("Action"), Width = DataGridLength.Auto, MinWidth = 82
            });
            logTable.Columns.Add(new DataGridTextColumn {
                Header = "状态", Binding = new Binding("Result"), Width = DataGridLength.Auto, MinWidth = 88,
                ElementStyle = (Style)Application.Current.FindResource("LogResultText")
            });
            AutomationProperties.SetName(logTable, "最近任务");
            DataGridHeaderRounding.Attach(logTable);
            logTable.SelectionChanged += (sender, args) => SelectLog();
            taskEmpty = Hint("暂无任务");
            taskEmpty.HorizontalAlignment = HorizontalAlignment.Center;
            taskEmpty.VerticalAlignment = VerticalAlignment.Center;
            taskEmpty.IsHitTestVisible = false;
            var tableContent = new Grid();
            tableContent.Children.Add(logTable);
            tableContent.Children.Add(taskEmpty);
            var tableCard = Card(tableContent, "Surface");
            tableCard.Padding = new Thickness(7);
            Grid.SetRow(tableCard, 1);
            logPane.Children.Add(tableCard);

            logDetail.IsReadOnly = true;
            logDetail.Background = Brushes.Transparent;
            logDetail.SetResourceReference(Control.ForegroundProperty, "Ink");
            logDetail.Padding = new Thickness(0);
            logDetail.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            logDetail.BorderThickness = new Thickness(0);
            AutomationProperties.SetName(logDetail, "任务文字详情");
            AutomationProperties.SetName(timelineView, "任务耗时瀑布图");
            timelineView.Margin = new Thickness(0, 0, 0, 2);
            timelineView.StageActivated += stage => ShowDetailMode(true, true);
            showPassword = Button("显示密码", ShowTaskPassword,
                "输入密码库解锁密码后显示此任务使用的密码");
            showPassword.Visibility = Visibility.Collapsed;
            retryTask = Button("重试", () =>
            {
                var row = logTable.SelectedItem as LogRow;
                if (row != null)
                    SendAfterSaving("retry-task", row.Key);
            }, "使用当前设置重新运行此任务");
            pauseTask = Button("暂停", PauseSelectedTask, "暂停或继续这个正在运行的任务");
            cancelTask = Button("取消任务", CancelSelectedTask, "结束这个正在运行的任务；已写出的文件会保留");
            pauseTask.Visibility = cancelTask.Visibility = Visibility.Collapsed;
            openOutput = Button("打开产物", OpenTaskOutput, "打开文件夹，或用默认应用打开文件");
            copyTaskPath = Button("复制路径", () =>
            {
                var row = logTable.SelectedItem as LogRow;
                if (row != null)
                    Send("copy-task-path", row.Key);
            }, "有产物时复制产物路径，否则复制源路径");
            var actions = new WrapPanel {
                Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center
            };
            foreach (var button in new[] { showPassword, retryTask, pauseTask, cancelTask, openOutput, copyTaskPath })
            {
                button.MinHeight = 28;
                button.FontSize = 13;
                button.Padding = new Thickness(9, 3, 9, 3);
                button.Margin = new Thickness(4, 0, 0, 0);
                actions.Children.Add(button);
            }
            var details = new Paragraph(taskDetailText);
            logDetail.Document = new FlowDocument(details);

            var views = new Grid { Margin = new Thickness(0, 2, 0, 0) };
            views.Children.Add(timelineView);
            views.Children.Add(logDetail);

            var header = new Grid { Margin = new Thickness(2, 0, 2, 0) };
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.Children.Add(DetailViewSwitch());
            taskTotal.Margin = new Thickness(10, 0, 10, 0);
            taskTotal.VerticalAlignment = VerticalAlignment.Center;
            taskTotal.TextTrimming = TextTrimming.CharacterEllipsis;
            taskTotal.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            Grid.SetColumn(taskTotal, 1);
            header.Children.Add(taskTotal);
            Grid.SetColumn(actions, 2);
            header.Children.Add(actions);

            var detailContent = new Grid();
            detailContent.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            detailContent.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            detailContent.Children.Add(header);
            Grid.SetRow(views, 1);
            detailContent.Children.Add(views);
            detailCard = Card(detailContent, "Surface");
            detailCard.Padding = new Thickness(6, 5, 6, 2);
            detailCard.Margin = new Thickness(0, 10, 0, 0);
            Grid.SetRow(detailCard, 2);
            logPane.Children.Add(detailCard);
            ShowDetailMode(false);
            SelectLog();
            return logPane;
        }

        private static TextBlock FlowText(string text, double size)
        {
            var block = new TextBlock { Text = text, FontSize = size, TextWrapping = TextWrapping.Wrap };
            block.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
            return block;
        }

        private FrameworkElement BuildPipelineTabs()
        {
            var extractPanel = BuildFlowPanel("extract");
            var previewPanel = BuildFlowPanel("preview");
            var watchPanel = BuildFlowPanel("watch");
            var panels = new[] { extractPanel, previewPanel, watchPanel };
            previewPanel.Visibility = Visibility.Collapsed;
            watchPanel.Visibility = Visibility.Collapsed;

            var frame = new Border {
                CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1),
                Padding = new Thickness(3), Margin = new Thickness(0, 0, 0, 10),
                HorizontalAlignment = HorizontalAlignment.Left
            };
            frame.SetResourceReference(Border.BorderBrushProperty, "ControlStroke");
            frame.SetResourceReference(Border.BackgroundProperty, "ControlFill");
            AutomationProperties.SetName(frame, "流水线切换");

            var grid = new Grid();
            var buttons = new ToggleButton[3];
            string[] labels = { "解压流水线", "预览流水线", "监听流水线" };
            bool switching = false;
            Action<int> select = index =>
            {
                if (switching)
                    return;
                switching = true;
                try
                {
                    for (int j = 0; j < buttons.Length; j++)
                        buttons[j].IsChecked = j == index;
                }
                finally
                {
                    switching = false;
                }
                for (int j = 0; j < panels.Length; j++)
                    panels[j].Visibility = j == index ? Visibility.Visible : Visibility.Collapsed;
            };
            for (int i = 0; i < labels.Length; i++)
            {
                string label = Localization.T(labels[i]);
                var button = new ToggleButton {
                    Content = label, MinWidth = 102, Height = 30, Padding = new Thickness(14, 0, 14, 0),
                    FontSize = 12.5, FontWeight = FontWeights.Medium, IsTabStop = true, Focusable = true,
                    Cursor = Cursors.Hand, ToolTip = label
                };
                button.Style = (Style)Application.Current.FindResource("AppearanceSegment");
                AutomationProperties.SetName(button, labels[i]);
                int index = i;
                button.Checked += (sender, args) => { if (!switching && button.IsChecked == true) select(index); };
                button.Unchecked += (sender, args) =>
                {
                    if (!switching && button.IsChecked == false)
                    {
                        switching = true;
                        button.IsChecked = true;
                        switching = false;
                    }
                };
                button.PreviewKeyDown += (sender, args) =>
                {
                    int next = index;
                    if (args.Key == Key.Left)
                        next = Math.Max(0, index - 1);
                    else if (args.Key == Key.Right)
                        next = Math.Min(buttons.Length - 1, index + 1);
                    else
                        return;
                    args.Handled = true;
                    select(next);
                    buttons[next].Focus();
                };
                Grid.SetColumn(button, i);
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                grid.Children.Add(button);
                buttons[i] = button;
            }
            frame.Child = grid;

            buttons[0].IsChecked = true;
            var root = new DockPanel { Margin = new Thickness(0) };
            DockPanel.SetDock(frame, Dock.Top);
            root.Children.Add(frame);
            var host = new Grid();
            foreach (var panel in panels)
                host.Children.Add(panel);
            root.Children.Add(host);
            return root;
        }

        private FrameworkElement BuildFlowPanel(string kind)
        {
            var summary = FlowText("暂无流程数据", 12);
            summary.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            summary.TextWrapping = TextWrapping.Wrap;
            summary.Margin = new Thickness(2, 4, 2, 8);
            StackPanel list;
            if (kind == "extract") { list = extractFlowList; extractFlowSummary = summary; }
            else if (kind == "preview") { list = previewFlowList; previewFlowSummary = summary; }
            else { list = watchFlowList; watchFlowSummary = summary; }
            var scroll = new ScrollViewer {
                Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                CanContentScroll = false
            };
            var panel = new DockPanel { Margin = new Thickness(2) };
            DockPanel.SetDock(summary, Dock.Top);
            panel.Children.Add(summary);
            panel.Children.Add(scroll);
            AutomationProperties.SetName(panel, kind == "extract" ? "解压流水线视图" : kind == "preview" ? "预览流水线视图" : "监听流水线视图");
            return panel;
        }

        private void UpdateFlowPanel(string kind, string configText, string liveText)
        {
            bool extraction = kind == "extract";
            bool preview = kind == "preview";
            bool watch = kind == "watch";
            if (!extraction && !preview && !watch) return;
            string key = (configText ?? "") + "\n---LIVE---\n" + (liveText ?? "");
            if (extraction) { if (extractFlowRaw == key) return; extractFlowRaw = key; }
            else if (preview) { if (previewFlowRaw == key) return; previewFlowRaw = key; }
            else { if (watchFlowRaw == key) return; watchFlowRaw = key; }
            var list = extraction ? extractFlowList : preview ? previewFlowList : watchFlowList;
            var summary = extraction ? extractFlowSummary : preview ? previewFlowSummary : watchFlowSummary;
            list.Children.Clear();
            if (summary != null)
                summary.Text = extraction ? Localization.T("按当前设置生成的解压流程链路") : preview ? Localization.T("按当前设置生成的预览流程链路") : Localization.T("按当前设置生成的监听流水线");
            AppendFlowSection(configText, list, extraction, kind);
            if (!String.IsNullOrWhiteSpace(liveText))
            {
                var liveHead = FlowText(Localization.T("最近运行状态"), 13);
                liveHead.FontWeight = FontWeights.SemiBold;
                liveHead.Margin = new Thickness(0, 12, 0, 2);
                list.Children.Add(liveHead);
                AppendFlowSection(liveText, list, extraction, "");
            }
        }

        private sealed class FlowStepInfo
        {
            public int Order;
            public string Id = "";
            public string Status = "";
            public string Detail = "";
        }

        private sealed class FlowFrameInfo
        {
            public string Id = "";
            public int Depth;
            public string Label = "";
            public string Status = "";
            public List<FlowStepInfo> Steps = new List<FlowStepInfo>();
        }

        private static string FlowStepTitle(string id)
        {
            switch (id)
            {
                case "frame-setup": return "帧初始化";
                case "volume-preflight": return "分卷预检与归一";
                case "content-gate": return "内容识别门禁";
                case "precheck": return "解压前预检";
                case "exclude-rules": return "排除规则";
                case "archive-scan": return "内嵌扫描 / 切片";
                case "extract-list": return "列目录 / 加密检测";
                case "password-probe": return "密码探测";
                case "embedded-extract": return "7-Zip 解压";
                case "fallback-engines": return "回退引擎";
                case "extract-classify": return "结果判定";
                case "output-rules": return "删除规则 / 清理空目录";
                case "output-final-rename": return "最终产物改名";
                case "nested-mark": return "嵌套帧回溯清理";
                case "watch-layer": return "下载监视层标记";
                case "layout-folder": return "同名文件夹布局";
                case "layout-smart": return "智能布局";
                case "nested-expand": return "压入嵌套帧";
                case "nested-cleanup": return "嵌套中间包回收";
                case "copy-watch-before": return "监视复制前通知";
                case "copy-outputs": return "复制到目标目录";
                case "copy-delete-originals": return "复制后删除原产物";
                case "copy-watch-after": return "监视复制后通知";
                case "finalize-maintain": return "维护密码记录";
                case "mojibake-auto": return "乱码检测 / 自动还原";
                case "mojibake-tool": return "乱码工具兜底";
                case "finalize-mojibake": return "延迟复制兜底";
                case "finalize-delete-sources": return "删除源文件";
                case "preview-connect": return "连接与初始化";
                case "preview-load": return "读取目录 / 规则投影";
                case "preview-probe-plan": return "探测计划";
                case "preview-password": return "密码阶段";
                case "preview-node-probe": return "逐层探测";
                case "preview-close": return "关闭与清理";
                case "load": return "读取目录与编码";
                case "preview-cache": return "预览缓存";
                case "password-stage": return "密码处理";
                case "depth-guard": return "探测预算与深度限制";
                case "direct-expand": return "按当前后缀展开";
                case "embedded-expand": return "内藏压缩包探测";
                case "probe-cleanup": return "探测临时清理";
                case "auto-probe-disabled": return "后台自动探测";
                case "preview-rules": return "排除 / 删除 / 重命名规则";
                case "tree-projection": return "预览结构投影";
                case "write-cache": return "写入预览缓存";
                case "close-cleanup": return "关闭与清理";
                default: return id;
            }
        }

        private static string FlowStepDetailFallback(string id)
        {
            switch (id)
            {
                case "frame-setup": return "创建隔离临时目录、设置工作目录、准备结果报告";
                case "volume-preflight": return "分卷归一到第一卷；缺卷/未下完等待；RAR5 .r32 单卷不误判";
                case "content-gate": return "内容识别开关控制的入口门禁";
                case "precheck": return "检查目标盘/临时盘空间与同名冲突";
                case "exclude-rules": return "按当前排除扩展名/名称重新生成 7-Zip 排除参数";
                case "archive-scan": return "内容探测/内嵌扫描/切片/--as-ext 别名，取消时清理临时切片";
                case "extract-list": return "7-Zip 列目录探测加密与读取状态";
                case "password-probe": return "密码库/字典/手动输入与自动保存策略";
                case "embedded-extract": return "7-Zip x 解压（密码/排除参数/别名切片）";
                case "fallback-engines": return "bsdtar / WinRAR 回退重试";
                case "extract-classify": return "产物检查、空包成功、失败归类、临时清理";
                case "output-rules": return "deleteExp 移入回收站并清理空目录；改名规则已移至最终产物步骤";
                case "output-final-rename": return "全部嵌套解压完成后，对最终产物应用 renameExt/renameName/renameExp";
                case "nested-mark": return "嵌套帧入栈/出栈标记；出栈时回收成功解开的单卷中间包";
                case "watch-layer": return "下载监视层标记嵌套/外层路径，回溯时恢复";
                case "layout-smart": return "单顶层保留，多顶层直接放入，不套压缩包名文件夹";
                case "layout-folder": return "创建同名文件夹并按需编号";
                case "nested-expand": return "按嵌套开关展开内层/顶层嵌套压缩包";
                case "nested-cleanup": return "回收成功解开的单卷嵌套中间包";
                case "copy-watch-before": return "下载监视复制前通知";
                case "copy-outputs": return "回溯阶段复制文件/文件夹到目标文件夹（含复制确认与取消清理）";
                case "copy-delete-originals": return "复制成功后按配置删除解压产物";
                case "copy-watch-after": return "下载监视复制后通知";
                case "finalize-maintain": return "维护密码使用次数与成功密码缓存";
                case "mojibake-auto": return "检测乱码名并按编码往返校验自动还原";
                case "mojibake-tool": return "调用修复工具并在改名完成后自动关闭";
                case "finalize-mojibake": return "无工具调用时执行延迟复制";
                case "finalize-delete-sources": return "按配置在成功后删除源文件";
                case "preview-connect": return "连接设置窗口并初始化预览状态";
                case "preview-load": return "解析目录、探测编码、应用规则并渲染树";
                case "preview-probe-plan": return "缓存检查、外层密码门、候选与阶段计划";
                case "preview-password": return "外层/内层密码库、解锁与手动输入";
                case "preview-node-probe": return "逐节点运行 preview-probe 步骤";
                case "preview-close": return "断开连接并清理预览临时目录";
                case "load": return "读取压缩包目录与文件名编码";
                case "preview-cache": return "复用/写入预览缓存";
                case "password-stage": return "验证外层/内层密码";
                case "depth-guard": return "限制探测深度、候选数和体积";
                case "direct-expand": return "按当前后缀展开嵌套";
                case "embedded-expand": return "内容识别内藏压缩包";
                case "probe-cleanup": return "失败/取消时清理探测临时目录";
                case "preview-rules": return "排除/删除/重命名规则";
                case "tree-projection": return "投影预计解压结构";
                case "write-cache": return "写入目录/树缓存";
                case "close-cleanup": return "关闭连接并清理预览临时目录";
                default: return "";
            }
        }

        private static string FlowPhase(string id)
        {
            switch (id)
            {
                case "frame-setup":
                case "volume-preflight":
                case "content-gate":
                case "precheck":
                    return "准备与预检";
                case "exclude-rules":
                case "archive-scan":
                case "extract-list":
                case "password-probe":
                case "embedded-extract":
                case "fallback-engines":
                case "extract-classify":
                    return "解压引擎";
                case "output-rules":
                case "layout-folder":
                case "layout-smart":
                case "layout-direct":
                    return "输出整理与规则";
                case "output-final-rename":
                    return "最终产物";
                case "nested-mark":
                case "watch-layer":
                case "nested-expand":
                case "nested-cleanup":
                    return "嵌套展开";
                case "copy-watch-before":
                case "copy-outputs":
                case "copy-delete-originals":
                case "copy-watch-after":
                    return "复制结果";
                case "finalize-maintain":
                case "mojibake-auto":
                case "mojibake-tool":
                case "finalize-mojibake":
                case "finalize-delete-sources":
                    return "任务收尾";
                case "preview-connect":
                case "preview-load":
                case "preview-probe-plan":
                case "preview-password":
                case "load":
                case "preview-cache":
                case "password-stage":
                    return "加载与密码";
                case "preview-node-probe":
                    return "后台探测";
                case "depth-guard":
                case "direct-expand":
                case "embedded-expand":
                case "probe-cleanup":
                case "auto-probe-disabled":
                    return "后台探测";
                case "preview-rules":
                case "tree-projection":
                case "write-cache":
                    return "结构与规则";
                case "preview-close":
                case "close-cleanup":
                    return "收尾";
                default:
                    return "";
            }
        }

        private Brush FlowResourceBrush(string key, Brush fallback)
        {
            return TryFindResource(key) as Brush ?? fallback;
        }

        private static Color FlowStatusColor(string status)
        {
            switch (status)
            {
                case "已启用":
                case "完成":
                case "回溯完成":
                case "done":
                    return Color.FromRgb(34, 139, 96);
                case "执行中":
                case "运行中":
                case "检查中":
                case "running":
                    return Color.FromRgb(214, 128, 28);
                case "回溯中":
                    return Color.FromRgb(67, 126, 196);
                case "已停止":
                case "提前停止":
                case "取消":
                case "cancelled":
                    return Color.FromRgb(196, 68, 68);
                case "等待":
                    return Color.FromRgb(130, 138, 150);
                case "未启用":
                    return Color.FromRgb(145, 150, 160);
                case "已配置":
                case "configured":
                default:
                    return Color.FromRgb(72, 126, 196);
            }
        }

        private Border FlowBadge(string text, Color color)
        {
            return new Border {
                CornerRadius = new CornerRadius(9),
                Padding = new Thickness(8, 2, 8, 2),
                BorderThickness = new Thickness(1),
                BorderBrush = new SolidColorBrush(color),
                Background = new SolidColorBrush(Color.FromArgb(32, color.R, color.G, color.B)),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock {
                    Text = LocalizeFlowStatus(text), FontSize = 11, FontWeight = FontWeights.Medium,
                    Foreground = new SolidColorBrush(color)
                }
            };
        }

        private FrameworkElement BuildFlowStepCard(FlowStepInfo step, FrameworkElement extra = null)
        {
            var color = FlowStatusColor(step.Status);
            bool disabled = step.Status == "未启用";
            var row = new Grid { Margin = new Thickness(0, 0, 0, 4), Opacity = disabled ? 0.68 : 1.0 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(26) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var rail = new Grid();
            var line = new Border {
                Width = 2, HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Stretch,
                Background = FlowResourceBrush("Line", Brushes.LightGray),
                Margin = new Thickness(0, 14, 0, 0)
            };
            rail.Children.Add(line);
            var dot = new Ellipse {
                Width = 10, Height = 10, Fill = new SolidColorBrush(color),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 9, 0, 0)
            };
            rail.Children.Add(dot);
            row.Children.Add(rail);
            var detailText = step.Detail;
            var card = new Border {
                CornerRadius = new CornerRadius(7), BorderThickness = new Thickness(1),
                Padding = new Thickness(9, 5, 9, 5)
            };
            card.SetResourceReference(Border.BackgroundProperty, "ControlFill");
            card.SetResourceReference(Border.BorderBrushProperty, "Line");
            var content = new StackPanel();
            var top = new Grid();
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var titleRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            var orderBadge = new Border {
                CornerRadius = new CornerRadius(9), Padding = new Thickness(6, 1, 6, 1),
                Margin = new Thickness(0, 0, 7, 0), VerticalAlignment = VerticalAlignment.Center
            };
            orderBadge.SetResourceReference(Border.BackgroundProperty, "Line");
            orderBadge.Child = new TextBlock {
                Text = step.Order.ToString(), FontSize = 10.5,
                Foreground = FlowResourceBrush("Muted", Brushes.Gray)
            };
            titleRow.Children.Add(orderBadge);
            var title = FlowText(FlowStepTitle(step.Id), 12.5);
            title.FontWeight = FontWeights.SemiBold;
            titleRow.Children.Add(title);
            top.Children.Add(titleRow);
            var badge = FlowBadge(step.Status, color);
            Grid.SetColumn(badge, 1);
            top.Children.Add(badge);
            content.Children.Add(top);
            if (!String.IsNullOrWhiteSpace(detailText))
            {
                var detail = FlowText(detailText, 12);
                detail.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                detail.Margin = new Thickness(0, 3, 0, 0);
                content.Children.Add(detail);
            }
            card.Child = content;
            FrameworkElement right = card;
            if (extra != null)
            {
                var rightStack = new StackPanel();
                rightStack.Children.Add(card);
                rightStack.Children.Add(extra);
                right = rightStack;
            }
            Grid.SetColumn(right, 1);
            row.Children.Add(right);
            AutomationProperties.SetName(row, "流程步骤 " + FlowStepTitle(step.Id));
            return row;
        }

        private void AppendFlowSection(string text, StackPanel list, bool hideWatchSteps = false, string recursionKind = "")
        {
            if (String.IsNullOrWhiteSpace(text)) return;
            string title = "", meta = "", state = "", updated = "";
            var frames = new List<FlowFrameInfo>();
            var frameMap = new Dictionary<string, FlowFrameInfo>();
            foreach (var rawLine in text.Replace("\r", "").Split('\n'))
            {
                var line = rawLine.TrimEnd();
                if (line.StartsWith("title=")) { title = line.Substring(6); continue; }
                if (line.StartsWith("meta=")) { meta = line.Substring(5); continue; }
                if (line.StartsWith("state=")) { state = line.Substring(6); continue; }
                if (line.StartsWith("updated=")) { updated = line.Substring(8); continue; }
                if (line.StartsWith("frame="))
                {
                    var parts = line.Substring(6).Split('\t');
                    if (parts.Length < 4) continue;
                    int depth = 0; int.TryParse(parts[1], out depth);
                    var frame = new FlowFrameInfo { Id = parts[0], Depth = depth, Label = parts[2], Status = parts[3] };
                    frames.Add(frame);
                    frameMap[frame.Id] = frame;
                    continue;
                }
                if (line.StartsWith("step="))
                {
                    var parts = line.Substring(5).Split('\t');
                    if (parts.Length < 4) continue;
                    int order = 0; int.TryParse(parts[1], out order);
                    FlowFrameInfo frame;
                    if (!frameMap.TryGetValue(parts[0], out frame))
                    {
                        frame = new FlowFrameInfo { Id = parts[0] };
                        frames.Add(frame);
                        frameMap[frame.Id] = frame;
                    }
                    if (hideWatchSteps && (parts[2] == "watch-layer" || parts[2] == "copy-watch-before" || parts[2] == "copy-watch-after"))
                        continue;
                    frame.Steps.Add(new FlowStepInfo {
                        Order = order, Id = parts[2], Status = parts[3],
                        Detail = parts.Length > 4 ? parts[4] : ""
                    });
                }
            }
            // 顶部概览卡片：标题、配置/运行状态、当前开关摘要。
            if (title != "" || meta != "" || state != "")
            {
                var hero = new Border {
                    CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1),
                    Padding = new Thickness(12, 9, 12, 9), Margin = new Thickness(0, 2, 0, 8)
                };
                hero.SetResourceReference(Border.BackgroundProperty, "ControlFill");
                hero.SetResourceReference(Border.BorderBrushProperty, "Line");
                var heroStack = new StackPanel();
                var heroTop = new Grid();
                heroTop.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                heroTop.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var heroTitle = FlowText(title != "" ? title : "SmartZip 流程", 14);
                heroTitle.FontWeight = FontWeights.SemiBold;
                heroTitle.VerticalAlignment = VerticalAlignment.Center;
                heroTop.Children.Add(heroTitle);
                var stateColor = FlowStatusColor(state != "" ? state : "configured");
                var stateBadge = FlowBadge(state != "" ? state : "已配置", stateColor);
                Grid.SetColumn(stateBadge, 1);
                heroTop.Children.Add(stateBadge);
                heroStack.Children.Add(heroTop);
                if (meta != "")
                {
                    var metaText = FlowText(meta, 12);
                    metaText.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                    metaText.Margin = new Thickness(0, 4, 0, 0);
                    heroStack.Children.Add(metaText);
                }
                if (updated != "")
                {
                    var updatedText = FlowText(updated, 11);
                    updatedText.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                    updatedText.Margin = new Thickness(0, 3, 0, 0);
                    heroStack.Children.Add(updatedText);
                }
                hero.Child = heroStack;
                list.Children.Add(hero);
            }
            var frameTargets = new Stack<Tuple<int, StackPanel>>();
            frameTargets.Push(Tuple.Create(-1, list));
            foreach (var frame in frames)
            {
                while (frameTargets.Count > 0 && frameTargets.Peek().Item1 >= frame.Depth)
                    frameTargets.Pop();
                var target = frameTargets.Count > 0 ? frameTargets.Peek().Item2 : list;
                var frameBox = BuildFlowFrameBox(frame, recursionKind);
                target.Children.Add(frameBox.Box);
                frameTargets.Push(Tuple.Create(frame.Depth, frameBox.Body));
            }
        }

        private FrameworkElement BuildNestedRecursionPreview(FlowFrameInfo frame, bool isExtract)
        {
            var titles = frame.Steps
                .Where(s => s.Status != "未启用")
                .Select(s => FlowStepTitle(s.Id))
                .ToList();
            string label = isExtract ? "嵌套解压帧" : "嵌套预览帧";
            if (titles.Count == 0)
                titles.Add(label);
            var wrap = new StackPanel { Margin = new Thickness(0, 4, 0, 2) };
            var caption = FlowText("↻ " + label + " · 递归复用同一套流程", 10.5);
            caption.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            caption.Margin = new Thickness(0, 0, 0, 3);
            wrap.Children.Add(caption);
            wrap.Children.Add(BuildMiniNestedBox(titles, 1, isExtract));
            return wrap;
        }

        private FrameworkElement BuildMiniNestedBox(List<string> titles, int depth, bool isExtract)
        {
            string label = isExtract ? "嵌套解压帧" : "嵌套预览帧";
            var box = new Border {
                CornerRadius = new CornerRadius(7), BorderThickness = new Thickness(1),
                Padding = new Thickness(depth == 1 ? 6 : 5),
                Margin = depth == 1 ? new Thickness(0, 0, 0, 2) : new Thickness(10, 4, 0, 0),
                Opacity = depth == 1 ? 1.0 : 0.94
            };
            box.SetResourceReference(Border.BackgroundProperty, "ControlFill");
            box.SetResourceReference(Border.BorderBrushProperty, depth == 1 ? "Line" : "Accent");
            var content = new StackPanel();
            var head = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 3) };
            var loop = FlowText("↻", 10.5);
            loop.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            loop.Margin = new Thickness(0, 0, 4, 0);
            head.Children.Add(loop);
            var title = FlowText(depth == 1 ? label : depth == 2 ? label + " · 再套一层" : label + " · 继续递归", depth == 1 ? 10.5 : 10);
            title.FontWeight = depth == 1 ? FontWeights.Medium : FontWeights.Normal;
            title.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            head.Children.Add(title);
            content.Children.Add(head);
            if (depth <= 2)
            {
                var chips = new WrapPanel();
                foreach (var chipTitle in titles)
                {
                    var chip = new Border {
                        CornerRadius = new CornerRadius(7), BorderThickness = new Thickness(1),
                        Padding = new Thickness(5, 1, 5, 1), Margin = new Thickness(0, 0, 3, 3),
                        Background = FlowResourceBrush("Line", Brushes.LightGray)
                    };
                    chip.Opacity = 0.72;
                    var text = FlowText(chipTitle, depth == 1 ? 9.5 : 9.0);
                    text.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
                    text.Margin = new Thickness(0);
                    chip.Child = text;
                    chips.Children.Add(chip);
                }
                content.Children.Add(chips);
                content.Children.Add(BuildMiniNestedBox(titles, depth + 1, isExtract));
            }
            else
            {
                var tail = FlowText(isExtract ? "↻ 再套一层…（最多 8 层后回溯）" : "↻ 再套一层…（受 previewMaxNested 等限制）", 9.5);
                tail.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                content.Children.Add(tail);
            }
            box.Child = content;
            return box;
        }

        private sealed class FlowFrameUI
        {
            public Border Box;
            public StackPanel Body;
        }

        private FlowFrameUI BuildFlowFrameBox(FlowFrameInfo frame, string recursionKind = "")
        {
            bool nested = frame.Depth > 0;
            var box = new Border {
                CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(nested ? 2 : 1),
                Padding = new Thickness(nested ? 10 : 10, 8, 10, 8),
                Margin = nested ? new Thickness(16, 5, 0, 2) : new Thickness(0, 2, 0, 6)
            };
            box.SetResourceReference(Border.BackgroundProperty, "ControlFill");
            if (nested)
                box.SetResourceReference(Border.BorderBrushProperty, "Accent");
            else
                box.SetResourceReference(Border.BorderBrushProperty, "Line");
            var body = new StackPanel();
            var head = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 5) };
            if (nested && recursionKind == "" && !frame.Label.StartsWith("嵌套") && !frame.Label.StartsWith("解压帧"))
            {
                var depthBadge = new Border {
                    CornerRadius = new CornerRadius(9), Padding = new Thickness(7, 1, 7, 1),
                    Margin = new Thickness(0, 0, 7, 0), VerticalAlignment = VerticalAlignment.Center
                };
                depthBadge.SetResourceReference(Border.BackgroundProperty, "Accent");
                depthBadge.Child = new TextBlock {
                    Text = "嵌套帧 " + frame.Depth, FontSize = 10.5,
                    Foreground = Brushes.White, FontWeight = FontWeights.Medium
                };
                head.Children.Add(depthBadge);
            }
            var frameTitle = FlowText(frame.Label != "" ? frame.Label : "流程帧", 12.5);
            frameTitle.FontWeight = FontWeights.SemiBold;
            frameTitle.VerticalAlignment = VerticalAlignment.Center;
            head.Children.Add(frameTitle);
            if (frame.Status != "")
            {
                var fbadge = FlowBadge(frame.Status, FlowStatusColor(frame.Status));
                fbadge.Margin = new Thickness(8, 0, 0, 0);
                head.Children.Add(fbadge);
            }
            body.Children.Add(head);
            string lastPhase = "";
            foreach (var step in frame.Steps)
            {
                var phase = FlowPhase(step.Id);
                if (phase != "" && phase != lastPhase)
                {
                    var phaseText = FlowText(phase, 11);
                    phaseText.FontWeight = FontWeights.Medium;
                    phaseText.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
                    phaseText.Margin = new Thickness(0, 7, 0, 4);
                    body.Children.Add(phaseText);
                    lastPhase = phase;
                }
                FrameworkElement extra = null;
                if ((recursionKind == "extract" || recursionKind == "watch") && step.Id == "nested-expand")
                    extra = BuildNestedRecursionPreview(frame, true);
                else if (recursionKind == "preview" && step.Id == "embedded-expand")
                    extra = BuildNestedRecursionPreview(frame, false);
                body.Children.Add(BuildFlowStepCard(step, extra));
            }
            box.Child = body;
            AutomationProperties.SetName(box, nested ? "嵌套解压帧" : "流程帧");
            return new FlowFrameUI { Box = box, Body = body };
        }

        private static string LocalizeFlowStatus(string status)
        {
            switch (status)
            {
                case "configured": return Localization.IsEnglish ? "configured" : "按当前配置";
                case "已配置": return Localization.IsEnglish ? "configured" : "已配置";
                case "running": return Localization.IsEnglish ? "running" : "运行中";
                case "done": return Localization.IsEnglish ? "done" : "已完成";
                case "closed": return Localization.IsEnglish ? "closed" : "已关闭";
                case "cancelled": return Localization.IsEnglish ? "cancelled" : "已取消";
                default: return status;
            }
        }

        private FrameworkElement DetailViewSwitch()
        {
            var frame = new Border {
                CornerRadius = new CornerRadius(7), BorderThickness = new Thickness(1),
                Padding = new Thickness(1), Margin = new Thickness(0, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center
            };
            frame.SetResourceReference(Border.BorderBrushProperty, "ControlStroke");
            frame.SetResourceReference(Border.BackgroundProperty, "ControlFill");
            AutomationProperties.SetName(frame, "任务明细视图");
            var grid = new Grid();
            waterfallTab = DetailViewTab("瀑布图");
            textTab = DetailViewTab("文字详情");
            waterfallTab.IsChecked = true;
            waterfallTab.Checked += (sender, args) => { if (!detailSwitchUpdating) ShowDetailMode(false, true); };
            textTab.Checked += (sender, args) => { if (!detailSwitchUpdating) ShowDetailMode(true, true); };
            waterfallTab.Unchecked += (sender, args) => { if (!detailSwitchUpdating) ShowDetailMode(detailTextMode, true); };
            textTab.Unchecked += (sender, args) => { if (!detailSwitchUpdating) ShowDetailMode(detailTextMode, true); };
            Grid.SetColumn(waterfallTab, 0);
            grid.Children.Add(waterfallTab);
            Grid.SetColumn(textTab, 1);
            grid.Children.Add(textTab);
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            frame.Child = grid;
            return frame;
        }

        private static ToggleButton DetailViewTab(string label)
        {
            var button = new ToggleButton {
                Content = label, MinWidth = 54, Height = 24, Padding = new Thickness(8, 0, 8, 0),
                FontSize = 12, FontWeight = FontWeights.Medium, IsTabStop = true, Focusable = true,
                Cursor = Cursors.Hand
            };
            button.Style = (Style)Application.Current.FindResource("AppearanceSegment");
            AutomationProperties.SetName(button, "显示" + label);
            button.ToolTip = label == "瀑布图"
                ? "按真实时间轴显示各步骤的耗时位置、长度和状态"
                : "查看原有的任务文字明细和完整步骤";
            return button;
        }

        private void ShowDetailMode(bool text, bool userInitiated = false)
        {
            if (userInitiated)
                detailUserChoice = true;
            detailTextMode = text;
            if (waterfallTab != null && textTab != null)
            {
                detailSwitchUpdating = true;
                try
                {
                    waterfallTab.IsChecked = !text;
                    textTab.IsChecked = text;
                }
                finally
                {
                    detailSwitchUpdating = false;
                }
            }
            timelineView.Visibility = text ? Visibility.Collapsed : Visibility.Visible;
            logDetail.Visibility = text ? Visibility.Visible : Visibility.Collapsed;
        }

        private void AddPage(string title, string group, string glyph, params FrameworkElement[] content)
        {
            pages.Add(new SettingsPage(title, group, glyph, ScrollablePage(title, content)));
        }

        private bool ShowChainVisible()
        {
            if (watchShowChainCheck != null)
                return watchShowChainCheck.IsChecked == true;
            return false;
        }

        private FrameworkElement WatchRecordsSection()
        {
            watchLogView = new WatchLogView(null, () => Send("watch-restart"), () => Send("watch-clear"), () => Send("watch-prune"), ShowChainVisible);
            var section = new StackPanel { Margin = new Thickness(0, 0, 0, 13) };
            var heading = Text("监视记录", 16, FontWeights.Medium);
            heading.Margin = new Thickness(0, 0, 0, 7);
            heading.Tag = "section";
            AutomationProperties.SetName(heading, "监视记录");
            section.Children.Add(heading);
            var hint = Hint("记录保存在数据目录的 watch-records.txt，随新记录自动刷新。可选中查看详情、复制路径、打开所在目录或产物、搜索、清空、重启监视、重试未完成项或清理失效标记；旧版只有 watch.log 时也会兼容显示。");
            hint.Margin = new Thickness(0, -2, 0, 7);
            section.Children.Add(hint);
            var card = Card(watchLogView, "Surface");
            card.Padding = new Thickness(10, 8, 10, 8);
            section.Children.Add(card);
            AutomationProperties.SetName(section, "监视记录区");
            return section;
        }

        private static FrameworkElement ScrollablePage(string title, params FrameworkElement[] content)
        {
            var sections = new StackPanel { Margin = new Thickness(0, 0, 8, 0) };
            foreach (var section in content)
                sections.Children.Add(section);
            var scroll = new ScrollViewer {
                Content = sections, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
            };
            AutomationProperties.SetName(scroll, title.EndsWith("设置", StringComparison.Ordinal) ? title : title + "设置");
            return Page(title, scroll);
        }

        private static FrameworkElement Page(string title, FrameworkElement content)
        {
            var page = new DockPanel { Margin = new Thickness(20, 3, 21, 12), MaxWidth = 1040 };
            var header = Text(title, 28);
            header.FontFamily = PageTitleFont;
            header.Margin = new Thickness(0, 0, 0, 13);
            DockPanel.SetDock(header, Dock.Top);
            page.Children.Add(header);
            page.Children.Add(content);
            return page;
        }

        private static FrameworkElement Section(string title, params FrameworkElement[] content)
        {
            var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 13) };
            var heading = Text(title, 16, FontWeights.Medium);
            heading.Margin = new Thickness(0, 0, 0, 7);
            heading.Tag = "section";
            AutomationProperties.SetName(heading, title);
            stack.Children.Add(heading);
            stack.Children.Add(Card(SettingRows(content)));
            return stack;
        }

        private static FrameworkElement SettingRows(params FrameworkElement[] content)
        {
            var rows = new StackPanel();
            DependencyPropertyChangedEventHandler updateDividers = (sender, args) => UpdateRowDividers(rows);
            foreach (var element in content)
            {
                var row = new Border {
                    Padding = new Thickness(13, 6, 13, 6),
                    Child = element
                };
                row.SetResourceReference(Border.BorderBrushProperty, "Line");
                row.SetBinding(VisibilityProperty, new Binding("Visibility") { Source = element });
                row.IsVisibleChanged += updateDividers;
                rows.Children.Add(row);
            }
            UpdateRowDividers(rows);
            return rows;
        }

        private static void UpdateRowDividers(StackPanel rows)
        {
            var divider = new Thickness(0);
            foreach (Border row in rows.Children)
            {
                if (row.Visibility != Visibility.Visible)
                    continue;
                row.BorderThickness = divider;
                divider = new Thickness(0, 1, 0, 0);
            }
        }

        private FrameworkElement MenuSection(string key, string heading, string description)
        {
            var choices = MenuActions.Select(action => CreateToggle(action.Item1, action.Item2)).ToArray();
            menus.Add(key, choices);
            var register = Button("应用" + heading + "设置", () => SendAfterSaving(new[] { "register", key }
                .Concat(choices.Select(choice => choice.IsChecked == true ? "1" : "0")).ToArray()));
            return Section(heading, new FrameworkElement[] { SettingDescription(description) }.Concat(choices)
                .Concat(new[] { ButtonRow(register) }).ToArray());
        }

        private FrameworkElement ClassicMenuSection()
        {
            classicMenuCheck = CreateToggle("使用 Windows 11 经典右键菜单（全局）",
                "把整个资源管理器的右键菜单切换为 Windows 10 经典样式。");
            classicMenuButton = Button("应用并重启资源管理器", ApplyClassicMenu);
            var section = Section("Windows 11 经典菜单",
                SettingDescription("Windows 11 的新右键菜单只接受带包身份的扩展，注册表写入的 SmartZip 子菜单默认在「显示更多选项」里。开启此项会把整个系统切回经典菜单，SmartZip 子菜单即可直接出现在一级菜单。\n\n这是系统级改动，影响所有程序和文件；Windows 更新后可能被重置，可随时在这里关闭恢复。"),
                classicMenuCheck, ButtonRow(classicMenuButton));
            if (WindowsBuild() < 22000)
                section.Visibility = Visibility.Collapsed;
            return section;
        }

        private void ApplyClassicMenu()
        {
            bool enable = classicMenuCheck.IsChecked == true;
            string message = enable
                ? "将把整个资源管理器的右键菜单切换为 Windows 10 经典样式，并重启资源管理器。\n\n此改动影响所有程序；Windows 更新后可能需要重新设置。\n\n继续吗？"
                : "将恢复 Windows 11 默认右键菜单，并重启资源管理器。\n\n继续吗？";
            if (!SettingsMessageDialog.Confirm(this, Localization.T("经典右键菜单"), Localization.T(message), Localization.T("继续")))
                return;
            classicMenuButton.IsEnabled = false;
            Send("classic-menu", enable ? "1" : "0");
        }

        private static int WindowsBuild()
        {
            try
            {
                using (var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
                {
                    int build;
                    return key != null && int.TryParse(Convert.ToString(key.GetValue("CurrentBuildNumber")), out build) ? build : 0;
                }
            }
            catch
            {
                return 0;
            }
        }

        private FrameworkElement Check(string key, string label, string description)
        {
            var check = CreateToggle(label, description);
            fields.Add(key, check);
            return check;
        }

        // 删除策略：总开关「删除原压缩包和中间产物」+ 两个保留粒度选项，映射到兼容 ini 键
        // delSource / delWhenHasPass / delIntermediate。总开关关闭时三项全部写 0（不删除任何东西）；
        // 总开关开启时取消勾选「保留原压缩包」= delSource=1/0，勾选 = 0/0；
        // 取消勾选「保留中间产物」= delIntermediate=1，勾选 = 0。
        // 旧配置 delWhenHasPass=1（含 1/1、0/1）在总开关开启且「保留原压缩包」关闭时保持原值不改写。
        private FrameworkElement DeleteSourceCard()
        {
            deleteMasterToggle = CreateToggle("删除原压缩包和中间产物",
                "开启后，成功解压后把最外层原压缩包和嵌套解压产生的中间压缩包移入回收站；可在下方分别保留其中一类。只有整次任务无失败、跳过、取消或复制问题时才删除；出现任一问题则保留原压缩包。");
            keepIntermediateToggle = CreateToggle("保留中间产物",
                "开启后，嵌套解压产生的中间压缩包保留在解压结果中，不回收；关闭时成功解压后回收中间压缩包。");
            keepOriginalToggle = CreateToggle("保留原压缩包",
                "开启后，最外层原压缩包保留不删除，只回收中间产物；关闭时回收成功解压的原压缩包。与「保留中间产物」不能同时开启；要全部保留请关闭上方总开关。");
            deleteMasterToggle.Checked += (sender, args) =>
            {
                if (!deleteSourceSyncing)
                    ApplyDeleteSourceMaster(true);
            };
            deleteMasterToggle.Unchecked += (sender, args) =>
            {
                if (!deleteSourceSyncing)
                    ApplyDeleteSourceMaster(false);
            };
            keepIntermediateToggle.Checked += (sender, args) => OnKeepOptionChanged(true);
            keepIntermediateToggle.Unchecked += (sender, args) => OnKeepOptionChanged(true);
            keepOriginalToggle.Checked += (sender, args) => OnKeepOptionChanged(false);
            keepOriginalToggle.Unchecked += (sender, args) => OnKeepOptionChanged(false);
            var options = new StackPanel { Margin = new Thickness(0, 2, 0, 0) };
            options.Children.Add(keepIntermediateToggle);
            keepOriginalToggle.Margin = new Thickness(0, 4, 0, 0);
            options.Children.Add(keepOriginalToggle);
            RefreshDeleteSourceChoice();
            return Card(SettingRows(deleteMasterToggle, options));
        }

        // 总开关切换：关闭时清空三个删除键（全部保留）；开启时按两个保留选项写回。
        private void ApplyDeleteSourceMaster(bool on)
        {
            if (delSourceField == null || delWhenHasPassField == null || delIntermediateField == null)
                return;
            deleteSourceSyncing = true;
            try
            {
                if (!on)
                {
                    delSourceField.IsChecked = false;
                    delWhenHasPassField.IsChecked = false;
                    delIntermediateField.IsChecked = false;
                    keepIntermediateToggle.IsChecked = false;
                    keepOriginalToggle.IsChecked = false;
                }
                else
                {
                    delIntermediateField.IsChecked = keepIntermediateToggle.IsChecked != true;
                    delSourceField.IsChecked = keepOriginalToggle.IsChecked != true;
                    delWhenHasPassField.IsChecked = false;
                }
                UpdateDeleteSourceOptionState();
            }
            finally
            {
                deleteSourceSyncing = false;
            }
            ScheduleSave();
        }

        // 两个「保留」选项互斥（总开关开启时至少删除一类）；按选项同步兼容 ini 键。
        private void OnKeepOptionChanged(bool intermediate)
        {
            if (deleteSourceSyncing || deleteMasterToggle == null || deleteMasterToggle.IsChecked != true)
                return;
            if (delSourceField == null || delWhenHasPassField == null || delIntermediateField == null)
                return;
            deleteSourceSyncing = true;
            try
            {
                if (intermediate)
                {
                    if (keepIntermediateToggle.IsChecked == true && keepOriginalToggle.IsChecked == true)
                    {
                        keepOriginalToggle.IsChecked = false;
                        delSourceField.IsChecked = false;
                        delWhenHasPassField.IsChecked = false;
                    }
                    delIntermediateField.IsChecked = keepIntermediateToggle.IsChecked != true;
                }
                else
                {
                    if (keepOriginalToggle.IsChecked == true && keepIntermediateToggle.IsChecked == true)
                    {
                        keepIntermediateToggle.IsChecked = false;
                        delIntermediateField.IsChecked = true;
                    }
                    delSourceField.IsChecked = keepOriginalToggle.IsChecked != true;
                    delWhenHasPassField.IsChecked = false;
                }
            }
            finally
            {
                deleteSourceSyncing = false;
            }
            ScheduleSave();
        }

        private void UpdateDeleteSourceOptionState()
        {
            bool on = deleteMasterToggle != null && deleteMasterToggle.IsChecked == true;
            if (keepIntermediateToggle != null)
            {
                keepIntermediateToggle.IsEnabled = on;
                keepIntermediateToggle.Opacity = on ? 1.0 : 0.45;
            }
            if (keepOriginalToggle != null)
            {
                keepOriginalToggle.IsEnabled = on;
                keepOriginalToggle.Opacity = on ? 1.0 : 0.45;
            }
        }

        private void RefreshDeleteSourceChoice()
        {
            if (deleteMasterToggle == null || delSourceField == null || delWhenHasPassField == null || delIntermediateField == null)
                return;
            deleteSourceSyncing = true;
            try
            {
                bool delAllOriginals = delSourceField.IsChecked == true || delWhenHasPassField.IsChecked == true;
                bool delIntermediate = delIntermediateField.IsChecked == true;
                bool on = delAllOriginals || delIntermediate;
                deleteMasterToggle.IsChecked = on;
                keepIntermediateToggle.IsChecked = on && !delIntermediate;
                keepOriginalToggle.IsChecked = on && !delAllOriginals;
                UpdateDeleteSourceOptionState();
            }
            finally
            {
                deleteSourceSyncing = false;
            }
        }

        // 主开关关闭时，将依赖它的子设置置灰禁用并保留配置；重新开启后恢复。
        private static void BindToggleToChildren(CheckBox toggle, params FrameworkElement[] children)
        {
            Action sync = () =>
            {
                bool on = toggle.IsChecked == true;
                foreach (var child in children)
                {
                    child.IsEnabled = on;
                    child.Opacity = on ? 1.0 : 0.45;
                }
            };
            toggle.Checked += (sender, args) => sync();
            toggle.Unchecked += (sender, args) => sync();
            sync();
        }

        // PowerToys 风格的主开关卡片：整块标题/说明区域点击展开或收起子设置，右侧开关只负责切换设置本身，
        // 最右侧上下箭头仅作状态指示（不参与点击、无悬停效果）；卡片之间保留间距。
        private FrameworkElement CollapsibleSettingCard(CheckBox toggle, FrameworkElement subRow, string automationName, string tip)
        {
            return CollapsibleSettingCard(toggle, new[] { subRow }, automationName, tip);
        }

        private FrameworkElement CollapsibleSettingCard(CheckBox toggle, FrameworkElement[] subRows, string automationName, string tip)
        {
            var cardContent = new StackPanel();
            var header = new ToggleButton {
                Style = (Style)Application.Current.FindResource("SettingExpandHeader"),
                IsChecked = false,
                ToolTip = tip,
                Content = toggle.Content
            };
            toggle.Content = null;
            toggle.VerticalAlignment = VerticalAlignment.Center;
            toggle.HorizontalAlignment = HorizontalAlignment.Right;
            AutomationProperties.SetName(header, automationName);
            AutomationProperties.SetHelpText(header, tip);
            var arrow = new Path {
                Data = Geometry.Parse("M 0,0 L 5,5 L 10,0"),
                Width = 10, Height = 6, Stretch = Stretch.Fill,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 2, 0),
                IsHitTestVisible = false, Focusable = false
            };
            arrow.SetResourceReference(Shape.StrokeProperty, "Muted");
            arrow.StrokeThickness = 1.4;
            arrow.StrokeStartLineCap = PenLineCap.Round;
            arrow.StrokeEndLineCap = PenLineCap.Round;
            var arrowHit = CreateArrowHitArea(header, arrow);
            var line = new Grid();
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.Children.Add(header);
            Grid.SetColumn(toggle, 1);
            line.Children.Add(toggle);
            Grid.SetColumn(arrowHit, 2);
            line.Children.Add(arrowHit);
            var mainBorder = new Border { Padding = new Thickness(13, 6, 13, 6), Child = line };
            cardContent.Children.Add(mainBorder);
            var subHost = new Grid { ClipToBounds = true, Height = 0, Visibility = Visibility.Collapsed };
            var divider = new Border { BorderThickness = new Thickness(0, 1, 0, 0), Child = SettingRows(subRows) };
            divider.SetResourceReference(Border.BorderBrushProperty, "Line");
            subHost.Children.Add(divider);
            cardContent.Children.Add(subHost);
            var card = Card(cardContent);
            header.Checked += (sender, args) =>
            {
                arrow.Data = Geometry.Parse("M 0,5 L 5,0 L 10,5");
                AnimateSubRow(card, subHost, true);
            };
            header.Unchecked += (sender, args) =>
            {
                arrow.Data = Geometry.Parse("M 0,0 L 5,5 L 10,0");
                AnimateSubRow(card, subHost, false);
            };
            return card;
        }

        private static void AnimateSubRow(Border card, FrameworkElement host, bool expand)
        {
            host.BeginAnimation(FrameworkElement.HeightProperty, null);
            if (expand)
            {
                host.Visibility = Visibility.Visible;
                host.Height = double.NaN;
                double available = card.ActualWidth > 0 ? card.ActualWidth : 800;
                host.Measure(new Size(available, double.PositiveInfinity));
                double target = host.DesiredSize.Height;
                if (target <= 0.5)
                {
                    host.Height = double.NaN;
                    return;
                }
                host.Height = 0;
                var animation = new DoubleAnimation(0, target, TimeSpan.FromMilliseconds(220)) {
                    EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
                };
                animation.Completed += (sender, args) =>
                {
                    host.BeginAnimation(FrameworkElement.HeightProperty, null);
                    host.Height = double.NaN;
                };
                host.BeginAnimation(FrameworkElement.HeightProperty, animation);
            }
            else
            {
                double from = host.ActualHeight;
                if (from <= 0.5)
                {
                    host.Height = 0;
                    host.Visibility = Visibility.Collapsed;
                    return;
                }
                var animation = new DoubleAnimation(from, 0, TimeSpan.FromMilliseconds(170)) {
                    EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut }
                };
                animation.Completed += (sender, args) =>
                {
                    host.BeginAnimation(FrameworkElement.HeightProperty, null);
                    host.Height = 0;
                    host.Visibility = Visibility.Collapsed;
                };
                host.BeginAnimation(FrameworkElement.HeightProperty, animation);
            }
        }

        // 箭头外观保持纯指示，但点击箭头所在区域同样切换展开/收起；不添加悬停背景或按钮外观。
        private static FrameworkElement CreateArrowHitArea(ToggleButton header, Path arrow)
        {
            var hit = new Border {
                Background = Brushes.Transparent,
                Padding = new Thickness(14, 0, 0, 0),
                Child = arrow,
                Cursor = Cursors.Hand
            };
            hit.MouseLeftButtonUp += (sender, args) =>
            {
                header.IsChecked = header.IsChecked != true;
                args.Handled = true;
            };
            return hit;
        }

        private static Border RowCard(params FrameworkElement[] rows)
        {
            return Card(SettingRows(rows));
        }

        private static FrameworkElement SectionCards(string title, params FrameworkElement[] cards)
        {
            var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 13) };
            var heading = Text(title, 16, FontWeights.Medium);
            heading.Margin = new Thickness(0, 0, 0, 7);
            heading.Tag = "section";
            AutomationProperties.SetName(heading, title);
            stack.Children.Add(heading);
            for (int i = 0; i < cards.Length; i++)
            {
                cards[i].Margin = new Thickness(0, i == 0 ? 0 : 8, 0, 0);
                stack.Children.Add(cards[i]);
            }
            return stack;
        }

        private CheckBox CreateToggle(string label, string description)
        {
            var check = new CheckBox { Style = (Style)Application.Current.FindResource("ToggleSwitch") };
            SetToggleLabel(check, label, description);
            return check;
        }

        private void SetToggleLabel(CheckBox check, string label, string description)
        {
            check.Content = SettingLabel(label, description);
            AutomationProperties.SetName(check, label);
            AutomationProperties.SetHelpText(check, description);
        }

        private FrameworkElement TextField(string key, string label, string description)
        {
            var input = new TextBox();
            fields.Add(key, input);
            return Row(label, description, input);
        }

        private FrameworkElement Combo(string key, string label, string description, params string[] options)
        {
            var combo = new ComboBox { MinWidth = 180, VerticalAlignment = VerticalAlignment.Center };
            foreach (var option in options)
                combo.Items.Add(option);
            combo.SelectedIndex = 0;
            fields.Add(key, combo);
            AutomationProperties.SetName(combo, label);
            AutomationProperties.SetHelpText(combo, description);
            return Row(label, description, combo);
        }

        private FrameworkElement PathField(string key, string label, string description, params string[] pickers)
        {
            var input = new TextBox();
            fields.Add(key, input);
            pathFields.Add(key);
            return Row(label, description, input, PathStatus(key, label, input),
                pickers.Select(picker => Button(picker, () => BrowsePath(key, input, picker))).ToArray());
        }

        private FrameworkElement Number(string key, string label, int max, string description, int autoValue = 0)
        {
            var input = CreateNumber(key, max);
            input.AutoDisplayValue = autoValue;
            input.VerticalAlignment = VerticalAlignment.Center;
            AutomationProperties.SetName(input, label);
            AutomationProperties.SetHelpText(input, description);
            var layout = new Grid();
            layout.ColumnDefinitions.Add(new ColumnDefinition());
            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.82, GridUnitType.Star), MaxWidth = 240 });
            var caption = SettingLabel(label, description);
            caption.Margin = new Thickness(0, 0, 13, 0);
            layout.Children.Add(caption);
            Grid.SetColumn(input, 1);
            layout.Children.Add(input);
            return layout;
        }

        private SettingsNumberBox CreateNumber(string key, int maximum, int minimum = 0)
        {
            var input = new SettingsNumberBox(minimum, maximum);
            fields.Add(key, input);
            return input;
        }

        private FrameworkElement Row(string label, string description, FrameworkElement input,
            FrameworkElement accessory = null, params Button[] tools)
        {
            var layout = new Grid();
            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.35, GridUnitType.Star), MaxWidth = 264 });
            layout.ColumnDefinitions.Add(new ColumnDefinition());
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var title = SettingTitle(label, description);
            title.Margin = new Thickness(0, 0, 13, 0);
            title.VerticalAlignment = VerticalAlignment.Center;
            layout.Children.Add(title);

            AutomationProperties.SetName(input, label);
            AutomationProperties.SetHelpText(input, description);
            var controls = new DockPanel { VerticalAlignment = VerticalAlignment.Center };
            foreach (Button tool in tools.Reverse())
            {
                DockPanel.SetDock(tool, Dock.Right);
                tool.Margin = new Thickness(6, 0, 0, 0);
                AutomationProperties.SetName(tool, label + " · " + tool.Content);
                controls.Children.Add(tool);
            }
            if (accessory != null)
            {
                DockPanel.SetDock(accessory, Dock.Right);
                controls.Children.Add(accessory);
            }
            controls.Children.Add(input);
            Grid.SetColumn(controls, 1);
            layout.Children.Add(controls);

            var hint = SettingDescription(description);
            hint.Margin = new Thickness(0, 2, 0, 0);
            Grid.SetRow(hint, 1);
            Grid.SetColumnSpan(hint, 2);
            layout.Children.Add(hint);
            return layout;
        }

        private StackPanel SettingLabel(string label, string description)
        {
            var caption = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            caption.Children.Add(SettingTitle(label, description));
            var hint = SettingDescription(description);
            hint.Margin = new Thickness(0, 2, 0, 0);
            caption.Children.Add(hint);
            return caption;
        }

        private TextBlock SettingTitle(string label, string description)
        {
            var title = Text(label);
            title.HorizontalAlignment = HorizontalAlignment.Left;
            title.Background = Brushes.Transparent;
            title.ToolTip = new ToolTip { Content = Text(description, 13), MaxWidth = 360 };
            title.SetBinding(ToolTipService.IsEnabledProperty, new Binding("IsChecked") { Source = compactMode });
            DisableToolTipOnKeyboardFocus(title);
            return title;
        }

        // SetShowsToolTipOnKeyboardFocus 是 .NET Framework 4.8 才新增的 WPF API。
        // 直接用会导致在 4.7.2 等旧运行时上打开设置窗口时抛 MissingMethodException，
        // 所以改为反射调用：旧运行时没有这个方法，本来也不会在键盘聚焦时弹 tooltip，跳过即可。
        private static readonly MethodInfo SetShowsToolTipOnKeyboardFocusMethod = typeof(ToolTipService).GetMethod(
            "SetShowsToolTipOnKeyboardFocus",
            BindingFlags.Public | BindingFlags.Static,
            null,
            new[] { typeof(DependencyObject), typeof(bool?) },
            null);

        private static void DisableToolTipOnKeyboardFocus(DependencyObject element)
        {
            if (SetShowsToolTipOnKeyboardFocusMethod == null) return;
            SetShowsToolTipOnKeyboardFocusMethod.Invoke(null, new object[] { element, (bool?)false });
        }

        private static WrapPanel ButtonRow(params Button[] buttons)
        {
            var row = new WrapPanel();
            foreach (var button in buttons)
            {
                button.Margin = new Thickness(0, 0, 6, 6);
                row.Children.Add(button);
            }
            return row;
        }

        private FrameworkElement LabeledTool(string label, Control field, string description = null)
        {
            var row = new StackPanel {
                Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(0, 0, 8, 6)
            };
            var text = description == null ? Text(label) : SettingTitle(label, description);
            text.Margin = new Thickness(0, 0, 6, 0);
            text.VerticalAlignment = VerticalAlignment.Center;
            row.Children.Add(text);
            row.Children.Add(field);
            return row;
        }

        private static Button Button(string label, Action click, string tip = null)
        {
            var button = new Button { Content = label, ToolTip = tip, Margin = new Thickness(6, 0, 0, 0) };
            button.Click += (sender, args) => click();
            return button;
        }

        private const string GitHubMarkGeometry = "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0 0 16 8c0-4.42-3.58-8-8-8z";

        private Button AboutIconButton(string glyph, string name, string tip, string openKey, bool gitHubMark = false)
        {
            FrameworkElement icon;
            if (gitHubMark)
            {
                var mark = new Path {
                    Data = Geometry.Parse(GitHubMarkGeometry), Width = 16, Height = 16, Stretch = Stretch.Uniform,
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                    IsHitTestVisible = false
                };
                mark.SetResourceReference(Shape.FillProperty, "Ink");
                icon = mark;
            }
            else
            {
                var block = new TextBlock {
                    Text = glyph, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                    FontSize = 15, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                    IsHitTestVisible = false
                };
                block.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
                icon = block;
            }
            var label = new TextBlock {
                Text = name, FontSize = 13, VerticalAlignment = VerticalAlignment.Center,
                TextWrapping = TextWrapping.NoWrap, Margin = new Thickness(8, 0, 0, 0)
            };
            var content = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            content.Children.Add(icon);
            content.Children.Add(label);
            var button = new Button {
                Content = content, ToolTip = tip, Margin = new Thickness(0, 0, 8, 6),
                Style = (Style)Application.Current.FindResource("IconButton")
            };
            button.SetResourceReference(Control.ForegroundProperty, "Ink");
            AutomationProperties.SetName(button, name);
            AutomationProperties.SetHelpText(button, tip);
            button.Click += (sender, args) => Send("open", openKey);
            return button;
        }

        private static TextBlock Text(string text, double size = 14, FontWeight? weight = null)
        {
            return new TextBlock { Text = text, FontSize = size, FontWeight = weight ?? FontWeights.Normal, TextWrapping = TextWrapping.Wrap };
        }

        private static TextBlock Hint(string text)
        {
            var hint = Text(text, 13);
            hint.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            return hint;
        }

        private TextBlock SettingDescription(string text)
        {
            var hint = Hint(text);
            hint.Style = settingDescriptionStyle;
            return hint;
        }

        private const string Folder = "选择文件夹";
        private const string Executable = "选程序";
        private const string IconFile = "选图标";
        private const string DictionaryFile = "选字典";
        private const string VaultFile = "选密码库";

        private void BrowsePath(string key, TextBox input, string picker)
        {
            if (picker == VaultFile)
            {
                string current = Environment.ExpandEnvironmentVariables(NormalizePathText(input.Text).Replace("%SmartZipDir%", parentFolder));
                string directory = current.Length == 0 ? "" : System.IO.Path.GetDirectoryName(current);
                var save = new SaveFileDialog {
                    Title = Localization.T("选择密码库文件"), Filter = Localization.T("密码库文件|*.txt;*.dic;*.lst|所有文件|*.*"),
                    FileName = current.Length == 0 ? Localization.T("SmartZip-密码库.txt") : System.IO.Path.GetFileName(current),
                    DefaultExt = ".txt", AddExtension = true, CheckPathExists = false, OverwritePrompt = false
                };
                if (directory != null && System.IO.Directory.Exists(directory))
                    save.InitialDirectory = directory;
                if (save.ShowDialog(this) == true)
                    input.Text = StoredPath(key, save.FileName);
                return;
            }
            if (picker == Folder)
            {
                using (var dialog = new Forms.FolderBrowserDialog { Description = Localization.T("选择文件夹") })
                {
                    string current = Environment.ExpandEnvironmentVariables(NormalizePathText(input.Text).Replace("%SmartZipDir%", parentFolder));
                    if (System.IO.Directory.Exists(current))
                        dialog.SelectedPath = current;
                    if (dialog.ShowDialog(new DialogOwner(this)) == Forms.DialogResult.OK)
                        input.Text = StoredPath(key, dialog.SelectedPath);
                }
                return;
            }
            var file = new OpenFileDialog {
                Filter = Localization.T(picker == IconFile ? "图标或程序|*.ico;*.exe"
                    : picker == DictionaryFile ? "密码字典|*.txt;*.dic;*.lst|所有文件|*.*"
                    : key == "winrarDir" ? "WinRAR|WinRAR.exe" : "程序|*.exe")
            };
            if (file.ShowDialog(this) == true)
                input.Text = StoredPath(key, file.FileName);
        }

        private string StoredPath(string key, string path)
        {
            path = NormalizePathText(path);
            string prefix = parentFolder + "\\";
            return key == "mojibakeExe" && path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)
                ? "%SmartZipDir%" + path.Substring(parentFolder.Length) : path;
        }

        internal void Receive(string[] data)
        {
            switch (data[0])
            {
                case "setting":
                    Control control;
                    if (fields.TryGetValue(data[1], out control))
                    {
                        var check = control as CheckBox;
                        var combo = control as ComboBox;
                        if (check != null)
                        {
                            check.IsChecked = data[2] == "1";
                            savedFields[data[1]] = check.IsChecked == true ? "1" : "0";
                        }
                        else if (combo != null)
                        {
                            string value = data[2];
                            if (!combo.Items.Contains(value))
                                value = combo.Items.Count > 0 ? combo.Items[0] as string ?? "" : "";
                            combo.SelectedItem = value;
                            savedFields[data[1]] = value;
                        }
                        else
                        {
                            string value = data[2] ?? "";
                            if (pathFields.Contains(data[1]))
                                value = NormalizePathText(value);
                            var number = control as SettingsNumberBox;
                            if (number != null)
                                number.SetStoredValue(value);
                            else
                                ((TextBox)control).Text = value;
                            savedFields[data[1]] = value;
                        }
                        // 外观和语言是窗口自身的状态，设置到达时立刻生效（不触发保存）。
                        if (data[1] == "appearance")
                        {
                            OnAppearanceSettingReceived(data[2]);
                        }
                        else if (data[1] == "language")
                        {
                            OnLanguageSettingReceived(data[2]);
                        }
                        else if (data[1] == "delSource" || data[1] == "delWhenHasPass" || data[1] == "delIntermediate")
                        {
                            RefreshDeleteSourceChoice();
                        }
                    }
                    break;
                case "rules":
                    if (data.Length > 1 && data[1] == WatchFoldersKey)
                    {
                        LoadWatchFolders(data);
                        break;
                    }
                    if (data.Length > 1 && data[1] == PasswordFilesKey)
                    {
                        LoadPasswordFiles(data);
                        break;
                    }
                    var field = rules[data[1]];
                    for (int i = 2; i < data.Length; i += 2)
                        field.Append(data[i]);
                    break;
                case "menu":
                    var menu = menus[data[1]];
                    for (int i = 0; i < menu.Length && i + 2 < data.Length; i++)
                        menu[i].IsChecked = data[i + 2] == "1";
                    break;
                case "classic-menu-status":
                    if (classicMenuCheck != null)
                    {
                        classicMenuCheck.IsChecked = data[1] == "1";
                        classicMenuButton.IsEnabled = true;
                    }
                    break;
                case "menu-labels":
                    foreach (var group in menus.Values)
                        for (int i = 0; i < group.Length && i + 1 < data.Length; i++)
                        {
                            var action = MenuActions[i];
                            string menuName = data[i + 1];
                            string description = action.Item2;
                            string displayDefault = Localization.T(action.Item1);
                            if (!string.IsNullOrWhiteSpace(menuName) && menuName != action.Item1 && menuName != displayDefault)
                                description += " 菜单名称设为「" + menuName + "」。";
                            SetToggleLabel(group[i], action.Item1, description);
                        }
                    if (isUpdatingMenuFields)
                        break;
                    isUpdatingMenuFields = true;
                    try
                    {
                        for (int i = 0; i < MenuFieldKeys.Length && i + 1 < data.Length; i++)
                        {
                            Control menuControl;
                            var input = fields.TryGetValue(MenuFieldKeys[i], out menuControl) ? menuControl as TextBox : null;
                            if (input == null)
                                continue;
                            savedFields[MenuFieldKeys[i]] = data[i + 1];
                            if (input.Text != data[i + 1])
                                input.Text = data[i + 1];
                        }
                    }
                    finally
                    {
                        isUpdatingMenuFields = false;
                    }
                    break;
                case "meta":
                    installedVersion = data[1];
                    version.Text = "SmartZip " + data[1];
                    homeVersion.Text = "当前版本 " + data[1];
                    buildTime.Text = "修改时间 " + data[2];
                    parentFolder = data[3].TrimEnd('\\');
                    // Settings arrive before the program folder is known; check %SmartZipDir%
                    // paths again now that it is available.
                    RefreshPathChecks();
                    commandExecutable = data.Length > 6 ? data[6] : parentFolder + "\\SmartZip.exe";
                    commandScript = data.Length > 7 ? data[7] : "";
                    PopulateReleaseNotes(data[1]);
                    break;
                case "update-status":
                    SetUpdateStatus(data[1], data[2], data[3]);
                    break;
                case "ready":
                    foreach (var rule in rules)
                        savedRules.Add(rule.Key, rule.Value.Items.Select(entry => entry.Value).ToArray());
                    settingsReady = body.IsEnabled = true;
                    NormalizeNestedOptions();
                    if (IsPasswordLibraryOpen)
                        EnterPasswordLibrary();
                    break;
                case "tasks":
                    LoadTasks(data);
                    break;
                case "flow-state":
                    if (data.Length > 2) UpdateFlowPanel(data[1], data[2], data.Length > 3 ? data[3] : "");
                    break;
                case "navigate":
                    NavigateToPage(data.Length > 1 ? data[1] : "");
                    break;
                case "detail":
                    var row = logTable.SelectedItem as LogRow;
                    if (row != null && data[1] == logGeneration && data[2] == row.Key)
                    {
                        taskDetailOriginal = data[3];
                        string localizedDetail = Localization.TranslateDetail(taskDetailOriginal);
                        if (taskDetailText.Text != localizedDetail)
                            taskDetailText.Text = localizedDetail;
                        taskHasPassword = data.Length > 4 && data[4] == "1";
                        showPassword.Visibility = taskHasPassword ? Visibility.Visible : Visibility.Collapsed;
                        taskOutputs = data.Skip(5).ToArray();
                        openOutput.IsEnabled = taskOutputs.Length > 0;
                    }
                    break;
                case "timeline":
                    LoadTimeline(data);
                    break;
                case "task-password":
                    SettingsMessageDialog.Info(this, Localization.T("任务密码"),
                        Localization.T("此任务使用的密码：\n\n") + data[1], false, true);
                    break;
                case "import-preview":
                    // data[2] 为 1 时首行是 SmartZip 以前导出的标题，直接跳过。
                    bool knownHeader = data.Length > 2 && data[2] == "1";
                    if (knownHeader)
                    {
                        string knownPreview = Localization.T("文件第一行是 SmartZip 以前导出的标题，导入时会跳过：\n\n") + data[1]
                            + Localization.T("\n\n是否继续导入？");
                        if (SettingsMessageDialog.Confirm(this, Localization.T("导入密码"), knownPreview, Localization.T("继续导入")))
                            Send("confirm-import", "skip");
                        else
                            CompletePasswordWrite();
                    }
                    else
                    {
                        string preview = Localization.T("文件第一行是：\n\n") + data[1] + Localization.T("\n\n如果这是标题行，选择「跳过标题」。\n")
                            + Localization.T("如果它也是密码（例如字典文件），选择「作为密码导入」。\n\n选择「取消」放弃导入。");
                        int choice = SettingsMessageDialog.Choice(this, Localization.T("导入密码"), preview,
                            Localization.T("跳过标题"), Localization.T("作为密码导入"));
                        if (choice == 1)
                            Send("confirm-import", "skip");
                        else if (choice == 0)
                            Send("confirm-import", "keep");
                        else
                            CompletePasswordWrite();
                    }
                    break;
                case "passwords":
                    if (IsPasswordLibraryOpen && !passwordReloadAfterWrite)
                        LoadPasswordList(data);
                    break;
                case "passwords-changed":
                    if (IsPasswordLibraryOpen && !passwordReloadAfterWrite)
                        LoadPasswordList(data);
                    CompletePasswordWrite();
                    break;
                case "password-protection-state":
                    if (IsPasswordLibraryOpen && !passwordReloadAfterWrite)
                        SetPasswordProtection(data[1], data[2] == "1");
                    break;
                case "password-operation-complete":
                    CompletePasswordWrite();
                    break;
                case "password-error":
                    StopPasswordRefresh();
                    SettingsMessageDialog.Info(this, Localization.T("密码库"), Localization.T(data[1]), true);
                    // 列表一直没送到时不能停在“正在读取密码库…”，提示重新进入本页再试。
                    if (!passwordListLoaded && passwordViewUnlocked)
                    {
                        passwordListHint = PasswordListErrorHint;
                        RefreshPasswordFilter();
                    }
                    CompletePasswordWrite();
                    break;
                case "config-imported":
                    ConfigurationImported(data[1]);
                    break;
                case "restart-close":
                    CloseForConfigurationRestart();
                    break;
                case "config-import-error":
                    RestoreAfterConfigurationImport();
                    SettingsMessageDialog.Info(this, Localization.T("导入配置失败"), Localization.T(data[1]), true);
                    SaveChanges();
                    break;
                case "settings-reset":
                    SettingsReset(data[1]);
                    break;
                case "saved":
                    CompleteSave();
                    break;
                case "save-error":
                    SaveFailed(data[1]);
                    break;
                case "status":
                    SetStatus(data[1]);
                    break;
                case "clear-password-read-status":
                    if (IsPasswordReadErrorStatus(status.Text))
                        SetStatus("");
                    break;
                case "watch-status":
                    watchStatus.Text = data[1];
                    // 修正监视文件夹后，「监视文件夹不存在」的旧提示会一直留在上方状态条；
                    // 监视状态变为运行中或已关闭时清除这条过期提示。
                    if ((data[1].StartsWith("运行中", StringComparison.Ordinal) || data[1].StartsWith("未启用", StringComparison.Ordinal)
                            || data[1].StartsWith("已启用，但还没有添加", StringComparison.Ordinal)
                            || data[1].StartsWith("Running", StringComparison.Ordinal) || data[1].StartsWith("Disabled", StringComparison.Ordinal)
                            || data[1].StartsWith("Enabled, but no folders", StringComparison.Ordinal))
                        && (status.Text.StartsWith("监视文件夹不存在", StringComparison.Ordinal)
                            || status.Text.StartsWith("请先选择要监视的文件夹", StringComparison.Ordinal)
                            || status.Text.StartsWith("Watch folder does not exist", StringComparison.Ordinal)
                            || status.Text.StartsWith("Choose folders to watch first", StringComparison.Ordinal)))
                        SetStatus("");
                    break;
                case "notice":
                    SettingsMessageDialog.Info(this, "SmartZip", Localization.T(data[1]));
                    break;
                case "error":
                    if (configurationImportPending)
                        RestoreAfterConfigurationImport();
                    SettingsMessageDialog.Info(this, "SmartZip", Localization.T(data[1]), true);
                    break;
            }
        }

        private string updateState = "";
        private string updateVersion = "";
        private string updateDetail = "";

        private void SetUpdateStatus(string state, string latestVersion, string detail)
        {
            updateState = state;
            updateVersion = latestVersion ?? "";
            updateDetail = detail ?? "";
            RenderUpdateStatus();
        }

        private void RenderUpdateStatus()
        {
            string state = updateState;
            string latestVersion = updateVersion;
            string detail = updateDetail;
            updateAvailable = state == "available";
            string text;
            switch (state)
            {
                case "checking": text = Localization.T("正在检查更新…"); break;
                case "latest": text = Localization.T("已是最新版本"); break;
                case "available":
                    text = Localization.T("可更新至 ") + latestVersion;
                    if (detail.Length > 0)
                        text += " · " + Localization.T(detail);
                    break;
                case "installing": text = Localization.T("正在启动更新…"); break;
                case "unavailable": text = Localization.T(detail); break;
                default: text = Localization.T("检查更新失败"); break;
            }

            homeUpdateStatus.Text = aboutUpdateStatus.Text = text;
            homeUpdateStatus.ToolTip = aboutUpdateStatus.ToolTip = state == "error" ? Localization.T(detail) : null;
            homeUpdateButton.Content = Localization.T(updateAvailable ? "立即更新" : "检查更新");
            if (updateAvailable)
                homeUpdateButton.Style = (Style)Application.Current.FindResource("PrimaryButton");
            else
                homeUpdateButton.ClearValue(StyleProperty);
            homeUpdateButton.Visibility = updateAvailable || state == "error" ? Visibility.Visible : Visibility.Collapsed;
            aboutCheckUpdateButton.IsEnabled = state != "checking" && state != "installing" && state != "unavailable";
        }

        private void LoadTasks(string[] data)
        {
            logGeneration = data[1];
            // Step updates only need fresh details for the selected task.
            if (logTable.ItemsSource != null && taskSnapshot.SequenceEqual(data.Skip(2)))
            {
                SelectLog();
                return;
            }
            taskSnapshot = data.Skip(2).ToArray();
            var selected = logTable.SelectedItem as LogRow;
            var rows = new List<LogRow>();
            for (int i = 2; i + 8 < data.Length; i += 9)
            {
                int sourceCount = int.Parse(data[i + 5], CultureInfo.InvariantCulture);
                rows.Add(new LogRow { Key = data[i], Time = data[i + 1], Source = data[i + 2],
                    File = sourceCount > 1 ? data[i + 2] + " 等 " + sourceCount + " 项" : data[i + 2],
                    Action = data[i + 3], Result = data[i + 4], CanCopy = sourceCount > 0, CanRetry = data[i + 6] == "1",
                    CanControl = data[i + 7] == "1", Paused = data[i + 8] == "1" });
            }
            var view = CollectionViewSource.GetDefaultView(rows);
            var oldView = logTable.ItemsSource as ICollectionView;
            if (oldView != null)
                foreach (var sort in oldView.SortDescriptions)
                    view.SortDescriptions.Add(sort);
            view.Filter = value =>
            {
                var row = (LogRow)value;
                string text = row.Time + " " + row.Source + " " + row.Action + " " + row.Result;
                return searchTerms.All(term => text.IndexOf(term, StringComparison.OrdinalIgnoreCase) >= 0);
            };
            updatingLogs = true;
            logTable.ItemsSource = view;
            if (selected != null)
            {
                logTable.SelectedItem = view.Cast<LogRow>().FirstOrDefault(row => row.Key == selected.Key);
                if (logTable.SelectedItem != null)
                    logTable.ScrollIntoView(logTable.SelectedItem);
            }
            updatingLogs = false;
            UpdateTaskEmpty();
            SelectLog();
        }

        private void LoadTimeline(string[] data)
        {
            var row = logTable.SelectedItem as LogRow;
            if (row == null || data.Length < 6 || data[1] != logGeneration || data[2] != row.Key)
                return;
            long total;
            long.TryParse(data[3], NumberStyles.Integer, CultureInfo.InvariantCulture, out total);
            bool measured = data[4] == "1";
            bool hasTiming = data[5] == "1";
            bool endUnknown = data.Length > 8 && data[8] == "1";
            var stages = new List<TaskStage>();
            for (int i = 9; i + 6 < data.Length; i += 7)
            {
                int id, parent;
                long startMs, durMs;
                if (!int.TryParse(data[i], NumberStyles.Integer, CultureInfo.InvariantCulture, out id))
                    continue;
                if (!int.TryParse(data[i + 1], NumberStyles.Integer, CultureInfo.InvariantCulture, out parent))
                    continue;
                if (!long.TryParse(data[i + 3], NumberStyles.Integer, CultureInfo.InvariantCulture, out startMs))
                    continue;
                if (!long.TryParse(data[i + 4], NumberStyles.Integer, CultureInfo.InvariantCulture, out durMs))
                    continue;
                stages.Add(new TaskStage {
                    Id = id, Parent = parent, Name = data[i + 2], StartMs = startMs,
                    DurMs = durMs, Status = data[i + 5], Kind = data[i + 6]
                });
            }
            if (!hasTiming)
            {
                timelineView.Show(new List<TaskStage>(), 0, false,
                    "无分步计时数据（旧任务）；已显示原文字详情");
                taskTotal.Text = "无分步计时数据（旧任务）";
                // 旧任务没有新结构：默认切到原文字详情；用户手动选过视图就不再改动。
                if (!detailUserChoice && !detailTextMode)
                    ShowDetailMode(true);
                return;
            }
            timelineView.Show(stages, total, measured);
            if (!measured)
                taskTotal.Text = "总耗时 未测量";
            else if (endUnknown)
                taskTotal.Text = "总耗时 ≥ " + TaskTimelineView.FormatDuration(total);
            else
                taskTotal.Text = "总耗时 " + TaskTimelineView.FormatDuration(total);
            if (!detailUserChoice && detailTextMode)
                ShowDetailMode(false);
        }

        private void UpdateTaskEmpty()
        {
            taskEmpty.Text = searchTerms.Length > 0 ? "没有匹配的任务" : "暂无任务";
            taskEmpty.Visibility = logTable.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        }

        private void SelectLog()
        {
            if (updatingLogs)
                return;
            var row = logTable.SelectedItem as LogRow;
            detailRow.Height = row == null ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
            detailCard.Visibility = row == null ? Visibility.Collapsed : Visibility.Visible;
            retryTask.IsEnabled = row != null && row.CanRetry;
            copyTaskPath.IsEnabled = row != null && row.CanCopy;
            bool canControl = row != null && row.CanControl;
            pauseTask.Visibility = cancelTask.Visibility = canControl ? Visibility.Visible : Visibility.Collapsed;
            pauseTask.IsEnabled = cancelTask.IsEnabled = canControl;
            pauseTask.Content = row != null && row.Paused ? "继续" : "暂停";
            string key = row == null ? null : row.Key;
            if (detailKey != key)
            {
                detailKey = key;
                taskDetailOriginal = "";
                taskDetailText.Text = "";
                timelineView.Clear();
                taskTotal.Text = "";
                ShowDetailMode(false);
                detailUserChoice = false;
                logDetail.ScrollToHome();
                taskOutputs = new string[0];
                taskHasPassword = false;
                showPassword.Visibility = Visibility.Collapsed;
                openOutput.IsEnabled = false;
            }
            if (row != null)
                Send("detail", logGeneration, row.Key);
        }

        private void PauseSelectedTask()
        {
            var row = logTable.SelectedItem as LogRow;
            if (row == null || !row.CanControl)
                return;
            Send(row.Paused ? "resume-task" : "pause-task", row.Key);
            SetStatus(row.Paused ? "正在继续任务…" : "正在暂停任务…");
        }

        private void CancelSelectedTask()
        {
            var row = logTable.SelectedItem as LogRow;
            if (row == null || !row.CanControl)
                return;
            if (!SettingsMessageDialog.Confirm(this, Localization.T("SmartZip - 取消任务"),
                Localization.T("取消会结束这个任务，已经写出的文件会保留。继续吗？"),
                Localization.T("取消任务"), Localization.T("继续任务")))
                return;
            Send("cancel-task", row.Key);
            SetStatus("正在取消任务…");
        }

        private void ShowTaskPassword()
        {
            var row = logTable.SelectedItem as LogRow;
            if (row == null || !taskHasPassword)
                return;
            string password = PromptForVaultPassword("显示任务密码",
                "请输入密码库解锁密码以显示此任务使用的密码。", "显示", false);
            if (password != null)
                Send("show-task-password", row.Key, password);
        }

        private void OpenTaskOutput()
        {
            var row = logTable.SelectedItem as LogRow;
            if (row == null || taskOutputs.Length == 0)
                return;
            if (taskOutputs.Length == 1)
            {
                Send("open-output", row.Key, "1");
                return;
            }

            var menu = new ContextMenu { PlacementTarget = openOutput, Placement = PlacementMode.Bottom };
            for (int i = 0; i < taskOutputs.Length; i++)
            {
                string index = (i + 1).ToString(CultureInfo.InvariantCulture);
                var item = new MenuItem { Header = Text(taskOutputs[i]) };
                item.Click += (sender, args) => Send("open-output", row.Key, index);
                menu.Items.Add(item);
            }
            menu.IsOpen = true;
        }

        private void SetStatus(string text)
        {
            status.Text = text ?? "";
            statusCard.Visibility = status.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            statusTimer.Stop();
            if (status.Text.Length != 0)
                statusTimer.Start();
        }

        // 深链接口：命令行参数（首帧页面）与宿主管道命令 "navigate <page>" 共用同一页面键。
        private static string NormalizeSettingsPageKey(string value)
        {
            string key = (value ?? "").Trim().ToLowerInvariant();
            if (key == "tasks" || key == "task-list" || key == "tasklist" || key == "task-log" || key == "tasklog" || key == "任务列表")
                return "tasks";
            return "";
        }

        private SettingsPage PageForKey(string value)
        {
            if (NormalizeSettingsPageKey(value) == "tasks")
                return taskPage;
            return null;
        }

        internal bool NavigateToPage(string value)
        {
            var page = PageForKey(value);
            if (page == null)
                return false;
            SelectPage(page);
            return true;
        }

        private void BringToFront()
        {
            if (WindowState == WindowState.Minimized)
                WindowState = WindowState.Normal;
            if (!IsVisible)
                Show();
            Activate();
        }

        // 已打开的设置窗口通过注册窗口消息切换页面并置前（不另开第二个窗口）。
        private IntPtr SettingsWndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (msg != 0 && (uint)msg == NavigateTaskListMessage)
            {
                handled = true;
                Dispatcher.BeginInvoke(new Action(() =>
                {
                    NavigateToPage("tasks");
                    BringToFront();
                }));
            }
            return IntPtr.Zero;
        }

        internal void Disconnect()
        {
            ExitCommand = null;
            saveTimer.Stop();
            allowClose = true;
            Close();
        }

        private void Send(params string[] values) { send(values); }

        private sealed class DialogOwner : Forms.IWin32Window
        {
            internal DialogOwner(Window window) { Handle = new System.Windows.Interop.WindowInteropHelper(window).Handle; }
            public IntPtr Handle { get; private set; }
        }

        private sealed class LogRow
        {
            internal string Key;
            internal string Source;
            internal bool CanRetry;
            internal bool CanCopy;
            internal bool CanControl;
            internal bool Paused;
            public string Time { get; set; }
            public string File { get; set; }
            public string Action { get; set; }
            public string Result { get; set; }
        }

    }
}
