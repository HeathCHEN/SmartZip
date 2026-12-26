using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private const double PasswordPageMinimumContentHeight = 570;
        private const int PasswordListMinimumVisibleRows = 5;
        private const int PasswordListMaximumVisibleRows = 10;
        // 32px action buttons plus 6px row padding and a 1px divider. Fractional DPI
        // makes the measured row a little taller than 45, so allow for that.
        private const double PasswordListRowHeight = 45.5;
        private const double PasswordListChromeFallbackHeight = 110;
        private const double PasswordListHeightSafety = 4;
        private const string PasswordFilesKey = "passFiles";
        private const string PasswordFilesLabel = "密码 / 字典文件";
        private const string PasswordListLoadingHint = "正在读取密码库…";
        private readonly StackPanel passwordFileRows = new StackPanel();
        private readonly List<PasswordFileRow> passwordFileEntries = new List<PasswordFileRow>();
        private string[] savedPasswordFiles = new string[0];
        private void ClearPasswordFilesForInternalVault()
        {
            foreach (var row in passwordFileEntries.ToArray())
            {
                foreach (var state in pathChecks.FindAll(state => state.Input == row.Input))
                    state.Timer.Stop();
                pathChecks.RemoveAll(state => state.Input == row.Input);
                passwordFileRows.Children.Remove(row.View);
            }
            passwordFileEntries.Clear();
            AddPasswordFileRow("");
            UpdatePasswordFileDividers();
            UpdatePasswordProtectionControls();
        }

        private sealed class PasswordFileRow
        {
            internal TextBox Input;
            internal FrameworkElement View;
        }
        private const string PasswordListErrorHint = "读取密码库失败";
        private static readonly PasswordCategory AllPasswordCategories = new PasswordCategory("*", "全部");
        private static readonly PasswordCategory UncategorizedPasswords = new PasswordCategory("", "未分类");
        private List<PasswordEntry> passwordEntries = new List<PasswordEntry>();
        private List<PasswordCategory> passwordCategories = new List<PasswordCategory>();
        private readonly ListBox passwordList = new ListBox();
        private readonly ComboBox passwordCategoryFilter = PasswordCategorySelector("密码分类筛选");
        private readonly TextBlock passwordCount = Hint("");
        private readonly TextBlock emptyPasswordList = Hint(PasswordListLoadingHint);
        private Button passwordExportButton;
        private Button renamePasswordCategory;
        private Button deletePasswordCategory;
        private Button refreshPasswordButton;
        private RotateTransform refreshPasswordGlyphRotate;
        private bool passwordRefreshPending;
        private FrameworkElement passwordPage;
        private FrameworkElement passwordPageBody;
        private FrameworkElement passwordOptions;
        private ScrollViewer passwordPageScroll;
        private FrameworkElement passwordListToolbar;
        private FrameworkElement passwordListCategoryBar;
        private FrameworkElement passwordListArea;
        private Border passwordListCard;
        private Border passwordLockedCard;
        private CheckBox passwordProtectionToggle;
        private ComboBox passwordUnlockMode;
        private FrameworkElement passwordUnlockModeRow;
        private Button unlockPasswordLibrary;
        private string passwordProtectionMode = "";
        private bool passwordViewReady;
        // 还不知道真实状态时先当作已解锁：列表区显示“正在读取密码库…”，
        // 而不是先闪一下空白或“还没有保存的密码”。
        private bool passwordViewUnlocked = true;
        private bool passwordListLoaded;
        private string passwordListHint = PasswordListLoadingHint;
        private bool passwordWritePending;
        private bool passwordReloadAfterWrite;

        private bool IsPasswordLibraryOpen
        {
            get { return activePage != null && ReferenceEquals(activePage.Content, passwordPage); }
        }

        private PasswordCategory SelectedPasswordCategory
        {
            get { return passwordCategoryFilter.SelectedItem as PasswordCategory ?? AllPasswordCategories; }
        }

        private ScrollViewer PasswordScroll
        {
            get { return passwordList.Template == null ? null : passwordList.Template.FindName("PasswordScroll", passwordList) as ScrollViewer; }
        }

        private FrameworkElement BuildPasswordLibrary()
        {
            var add = Button("新增密码", () => EditPassword(null));
            add.Style = (Style)Application.Current.FindResource("PrimaryButton");
            var import = Button("导入密码", ImportPasswords, "支持导入每行一个密码的字典文件、普通文本及旧版 SmartZip.ini；可在导入时选择首行是否为标题。导入的密码归入「未分类」。");
            passwordExportButton = Button("导出密码", ExportPasswords, "按字典格式导出全部密码：每行一个密码，无标题行，可直接作为字典文件使用。");
            passwordExportButton.IsEnabled = false;
            var commands = new StackPanel { Orientation = Orientation.Horizontal };
            commands.Children.Add(add);
            commands.Children.Add(import);
            commands.Children.Add(passwordExportButton);

            var title = Text("密码列表", 16, FontWeights.Medium);
            title.Tag = "section";
            AutomationProperties.SetName(title, title.Text);
            var heading = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            heading.Children.Add(title);
            heading.Children.Add(passwordCount);
            var refreshGlyph = new TextBlock {
                Text = "\uE72C", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                FontSize = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                IsHitTestVisible = false, RenderTransformOrigin = new Point(0.5, 0.5),
                RenderTransform = new RotateTransform(0)
            };
            refreshGlyph.SetResourceReference(TextBlock.ForegroundProperty, "Ink");
            refreshPasswordGlyphRotate = refreshGlyph.RenderTransform as RotateTransform;
            refreshPasswordButton = new Button {
                Content = refreshGlyph,
                Style = (Style)Application.Current.FindResource("IconButton"),
                Width = 30, Height = 30, MinHeight = 30, Padding = new Thickness(0),
                Background = Brushes.Transparent, BorderThickness = new Thickness(0),
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0),
                ToolTip = Localization.T("重新读取密码库和密码文件列表。")
            };
            AutomationProperties.SetName(refreshPasswordButton, Localization.T("刷新密码列表"));
            AutomationProperties.SetHelpText(refreshPasswordButton, Localization.T("重新读取密码库和密码文件列表。"));
            refreshPasswordButton.Click += (sender, args) => RefreshPasswordList();
            var headingRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            headingRow.Children.Add(heading);
            headingRow.Children.Add(refreshPasswordButton);

            var toolbar = new DockPanel { Margin = new Thickness(13, 9, 13, 9) };
            passwordListToolbar = toolbar;
            DockPanel.SetDock(commands, Dock.Right);
            toolbar.Children.Add(commands);
            toolbar.Children.Add(headingRow);

            var categoryLabel = Text("分类");
            categoryLabel.VerticalAlignment = VerticalAlignment.Center;
            categoryLabel.Margin = new Thickness(0, 0, 8, 0);
            passwordCategoryFilter.MinWidth = 112;
            passwordCategoryFilter.MaxWidth = 168;
            passwordCategoryFilter.ItemsSource = new[] { AllPasswordCategories, UncategorizedPasswords };
            passwordCategoryFilter.SelectedIndex = 0;
            var addCategory = Button("新增分类", () => EditPasswordCategory(null));
            renamePasswordCategory = Button("重命名", () => EditPasswordCategory(SelectedPasswordCategory));
            deletePasswordCategory = Button("删除分类", DeletePasswordCategory);
            ToolTipService.SetShowOnDisabled(deletePasswordCategory, true);
            var categoryBar = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(13, 0, 13, 9) };
            passwordListCategoryBar = categoryBar;
            categoryBar.Children.Add(categoryLabel);
            categoryBar.Children.Add(passwordCategoryFilter);
            categoryBar.Children.Add(addCategory);
            categoryBar.Children.Add(renamePasswordCategory);
            categoryBar.Children.Add(deletePasswordCategory);

            passwordList.Style = (Style)Application.Current.FindResource("PasswordList");
            AutomationProperties.SetName(passwordList, "已保存的密码");
            passwordList.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(PasswordRowAction));
            emptyPasswordList.Margin = new Thickness(13, 14, 13, 14);
            var listBody = new Grid();
            listBody.Children.Add(passwordList);
            listBody.Children.Add(emptyPasswordList);

            var listPanel = new DockPanel();
            DockPanel.SetDock(toolbar, Dock.Top);
            listPanel.Children.Add(toolbar);
            DockPanel.SetDock(categoryBar, Dock.Top);
            listPanel.Children.Add(categoryBar);
            var listBorder = new Border {
                BorderThickness = new Thickness(0, 1, 0, 0), Child = listBody
            };
            listBorder.SetResourceReference(Border.BorderBrushProperty, "Line");
            listPanel.Children.Add(listBorder);
            passwordListCard = Card(listPanel);
            passwordCategoryFilter.SelectionChanged += (sender, args) => RefreshPasswordFilter();
            RefreshPasswordFilter();

            var protection = BuildPasswordProtection();
            var probeToggle = (CheckBox)Check("passProbe", "并发解密",
                "同时启动多个 7-Zip 进程验证密码，适用于密码较多的情况；会占用更多 CPU 与磁盘资源，压缩包较大或设备性能较低时可关闭，改用逐个验证。");
            var probeThreads = CreateNumber("passProbeThreads", 16);
            int cores = Environment.ProcessorCount;
            int autoThreads = cores <= 2 ? cores : cores - 1;
            probeThreads.AutoDisplayValue = Math.Min(Math.Max(1, autoThreads), 8);
            probeThreads.VerticalAlignment = VerticalAlignment.Center;
            var probeThreadsRow = Row("并发数",
                "同时验证的密码数量。自动按 CPU 核数（最多 8）；关闭「并发解密」时无效。输入 0 恢复自动。", probeThreads);
            var autoAddPassRow = (CheckBox)Check("autoAddPass", "自动保存解压成功的密码",
                "将成功解压时使用且尚未保存的密码加入密码库，供后续自动尝试。");
            var dynamicPassSortRow = Check("dynamicPassSort", "优先尝试常用密码",
                "按成功使用次数调整密码库顺序，使用次数越多越靠前。");
            var autoRemoveRow = Number("autoRemovePass", "密码库保留上限", 3600,
                "解压后仅保留密码库前 N 条记录，超出部分将被删除。自动模式保留全部（最多 2000 条）；需开启「自动保存解压成功的密码」。输入 0 恢复自动。", 2000);
            BindToggleToChildren(autoAddPassRow, autoRemoveRow);
            var protectionCard = RowCard(protection, passwordUnlockModeRow);
            var autoAddCard = CollapsibleSettingCard(autoAddPassRow, autoRemoveRow,
                "自动保存密码设置", "展开或收起自动保存密码设置");

            var passwordFilesRow = PasswordFilesField(
                "可添加多个密码文件或字典文件（每行一个密码）。第一个非空文件作为密码库主文件（用于密码列表读写与保存），其余文件在密码库候选之后按列表顺序尝试；各文件中的密码会自动合并到主密码库并在密码列表中显示。支持 UTF-8/ANSI/UTF-16 编码，最多读取前 200 万条。");
            var passProbeMaster = (CheckBox)Check("passProbeEnabled", "密码探测",
                "主开关：关闭后不使用密码库、密码文件和字典文件自动尝试密码，仍可手动输入；展开后可管理密码文件，并配置常用密码排序与并发解密。");
            Func<FrameworkElement, Border> subRow = content =>
            {
                var border = new Border { Padding = new Thickness(13, 6, 13, 6), BorderThickness = new Thickness(0, 1, 0, 0), Child = content };
                border.SetResourceReference(Border.BorderBrushProperty, "Line");
                return border;
            };
            var dynamicSortRow = subRow(dynamicPassSortRow);
            var probeToggleRow = subRow(probeToggle);
            var probeThreadsSubRow = subRow(probeThreadsRow);
            var probeMasterCard = PasswordProbeMasterCard(passProbeMaster,
                new FrameworkElement[] { passwordFilesRow, dynamicSortRow, probeToggleRow, probeThreadsSubRow },
                "密码探测设置", "展开或收起密码探测设置");
            Action syncProbeState = () =>
            {
                bool master = passProbeMaster.IsChecked == true;
                bool concurrency = master && probeToggle.IsChecked == true;
                passwordFilesRow.IsEnabled = master;
                passwordFilesRow.Opacity = master ? 1.0 : 0.45;
                foreach (var row in new FrameworkElement[] { dynamicSortRow, probeToggleRow })
                {
                    row.IsEnabled = master;
                    row.Opacity = master ? 1.0 : 0.45;
                }
                probeThreadsSubRow.IsEnabled = concurrency;
                probeThreadsSubRow.Opacity = concurrency ? 1.0 : 0.45;
            };
            passProbeMaster.Checked += (sender, args) => syncProbeState();
            passProbeMaster.Unchecked += (sender, args) => syncProbeState();
            probeToggle.Checked += (sender, args) => syncProbeState();
            probeToggle.Unchecked += (sender, args) => syncProbeState();
            syncProbeState();
            passwordOptions = SectionCards("密码管理设置",
                probeMasterCard,
                protectionCard,
                autoAddCard);

            var page = new StackPanel { Height = PasswordPageMinimumContentHeight };
            passwordPageBody = page;
            passwordOptions.Margin = new Thickness(0, 0, 0, 8);
            unlockPasswordLibrary = Button("解锁密码库", UnlockPasswordLibrary);
            unlockPasswordLibrary.Style = (Style)Application.Current.FindResource("PrimaryButton");
            var locked = new DockPanel { Margin = new Thickness(13) };
            DockPanel.SetDock(unlockPasswordLibrary, Dock.Right);
            locked.Children.Add(unlockPasswordLibrary);
            locked.Children.Add(SettingLabel("密码库已锁定", "解锁后可查看和管理已保存的密码。"));
            passwordLockedCard = Card(locked);
            passwordLockedCard.VerticalAlignment = VerticalAlignment.Top;
            var listArea = new Grid { Height = PasswordPageMinimumContentHeight };
            passwordListArea = listArea;
            listArea.Children.Add(passwordListCard);
            listArea.Children.Add(passwordLockedCard);
            page.Children.Add(passwordOptions);
            page.Children.Add(listArea);
            UpdatePasswordProtectionControls();

            var pageScroll = new ScrollViewer {
                Content = page, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
            };
            passwordPageScroll = pageScroll;
            // Give the list a bounded viewport and keep it reachable in short windows.
            pageScroll.ScrollChanged += (sender, args) =>
            {
                if (args.OriginalSource == pageScroll && args.ViewportHeightChange != 0)
                    UpdatePasswordPageHeight();
            };
            // Hiding descriptions (compact mode) or the unlock mode row changes how much
            // room the settings card needs, so rebalance the list without waiting for a resize.
            passwordOptions.SizeChanged += (sender, args) => SchedulePasswordPageHeightUpdate();
            passwordList.PreviewMouseWheel += (sender, args) =>
            {
                if (pageScroll.ScrollableHeight == 0)
                    return;
                var scroll = PasswordScroll;
                if (scroll != null)
                {
                    // Pixel scrolling with fractional DPI can leave VerticalOffset a fraction
                    // below ScrollableHeight; use a small tolerance so reaching the bottom
                    // reliably forwards further wheel-down to the outer page scroll.
                    const double edge = 1.0;
                    bool atTop = scroll.VerticalOffset <= edge;
                    bool atBottom = scroll.VerticalOffset >= scroll.ScrollableHeight - edge;
                    if ((args.Delta > 0 && !atTop) || (args.Delta < 0 && !atBottom))
                        return;
                }
                args.Handled = true;
                pageScroll.RaiseEvent(new MouseWheelEventArgs(args.MouseDevice, args.Timestamp, args.Delta) {
                    RoutedEvent = Mouse.MouseWheelEvent
                });
            };
            return pageScroll;
        }

        private FrameworkElement BuildPasswordProtection()
        {
            passwordProtectionToggle = CreateToggle("密码库保护", "开启后加密保存密码库，使用时需输入解锁密码。");
            passwordProtectionToggle.Checked += ChangePasswordProtection;
            passwordProtectionToggle.Unchecked += ChangePasswordProtection;

            passwordUnlockMode = new ComboBox { MinWidth = 142, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(12, 0, 0, 0) };
            passwordUnlockMode.Items.Add("每次使用时解锁");
            passwordUnlockMode.Items.Add("重启前保持解锁");
            AutomationProperties.SetName(passwordUnlockMode, "解锁方式");
            passwordUnlockMode.SelectionChanged += (sender, args) =>
            {
                if (!passwordViewUnlocked || passwordProtectionMode.Length == 0 || passwordUnlockMode.SelectedIndex < 0)
                    return;
                string mode = passwordUnlockMode.SelectedIndex == 1 ? "restart" : "ask";
                if (mode != passwordProtectionMode)
                    StartPasswordWrite("password-protection", mode);
            };
            var modeRow = new DockPanel();
            DockPanel.SetDock(passwordUnlockMode, Dock.Right);
            modeRow.Children.Add(passwordUnlockMode);
            modeRow.Children.Add(SettingLabel("解锁方式", "可选择每次使用时解锁，或保持解锁至 Windows 重启或注销。"));
            passwordUnlockModeRow = modeRow;
            return passwordProtectionToggle;
        }

        private void UpdatePasswordProtectionControls()
        {
            bool protectedLibrary = passwordProtectionMode.Length != 0;
            bool available = passwordViewReady && !passwordWritePending;
            bool externalVault = PasswordLibraryUsesExternalFile();
            bool locked = !passwordViewUnlocked;
            passwordProtectionToggle.IsChecked = protectedLibrary;
            passwordProtectionToggle.IsEnabled = available;
            if (refreshPasswordButton != null)
                refreshPasswordButton.IsEnabled = available && passwordViewUnlocked;
            SetToggleLabel(passwordProtectionToggle, "密码库保护",
                externalVault ? "当前使用外部密码/字典文件（明文保存）。开启保护后会将密码迁入内置加密密码库，并清空「密码 / 字典文件」列表（外部文件本身不会被删除）。"
                    : "开启后加密保存密码库，使用时需输入解锁密码。");
            ToolTipService.SetToolTip(passwordProtectionToggle,
                externalVault ? "当前使用外部密码/字典文件（明文保存）。开启保护后会将密码迁入内置加密密码库，并清空文件列表（外部文件本身不会被删除）。" : null);
            passwordUnlockModeRow.Visibility = protectedLibrary ? Visibility.Visible : Visibility.Collapsed;
            passwordUnlockMode.SelectedIndex = passwordProtectionMode == "restart" ? 1 : 0;
            passwordUnlockMode.IsEnabled = available && passwordViewUnlocked;
            // 列表在读取期间也保持显示，Content 换成“正在读取密码库…”，
            // 只有确认锁定后才换成锁定卡片。
            passwordListCard.Visibility = locked ? Visibility.Collapsed : Visibility.Visible;
            passwordListCard.IsEnabled = available && passwordListLoaded;
            passwordLockedCard.Visibility = locked ? Visibility.Visible : Visibility.Collapsed;
            unlockPasswordLibrary.IsEnabled = available;
            SchedulePasswordPageHeightUpdate();
        }

        private void SetPasswordProtection(string mode, bool unlocked)
        {
            passwordProtectionMode = mode;
            passwordViewReady = true;
            passwordViewUnlocked = unlocked;
            if (!unlocked)
            {
                StopPasswordRefresh();
                ResetPasswordList(PasswordListLoadingHint);
            }
            UpdatePasswordProtectionControls();
        }

        private void ResetPasswordList(string hint)
        {
            passwordEntries = new List<PasswordEntry>();
            passwordCategories = new List<PasswordCategory>();
            passwordListLoaded = false;
            passwordListHint = hint;
            passwordCount.Text = "";
            passwordList.ItemsSource = null;
            passwordExportButton.IsEnabled = false;
            emptyPasswordList.Text = hint;
            emptyPasswordList.Visibility = Visibility.Visible;
            renamePasswordCategory.IsEnabled = false;
            deletePasswordCategory.IsEnabled = false;
            SchedulePasswordPageHeightUpdate();
        }

        private bool PasswordLibraryUsesExternalFile()
        {
            return CollectPasswordFiles().Length > 0;
        }

        private static bool IsPasswordReadErrorStatus(string text)
        {
            if (string.IsNullOrEmpty(text))
                return false;
            return text.StartsWith("密码库读取失败：", StringComparison.Ordinal)
                || text.StartsWith("密码库读取超时（网络共享无响应）：", StringComparison.Ordinal)
                || text.StartsWith("密码库文件不存在：", StringComparison.Ordinal)
                || text.StartsWith("Failed to read password library:", StringComparison.Ordinal)
                || text.StartsWith("Password library read timed out (network share not responding):", StringComparison.Ordinal)
                || text.StartsWith("Password library file does not exist:", StringComparison.Ordinal);
        }

        private void LeavePasswordLibrary()
        {
            Send("password-leave");
            passwordReloadAfterWrite = passwordWritePending;
            if (passwordProtectionMode.Length == 0)
                return;
            SetPasswordProtection(passwordProtectionMode, false);
        }

        private void RefreshPasswordList()
        {
            if (!passwordViewReady || !passwordViewUnlocked || passwordWritePending || passwordRefreshPending)
                return;
            passwordRefreshPending = true;
            passwordListHint = PasswordListLoadingHint;
            RefreshPasswordFilter();
            if (refreshPasswordGlyphRotate != null)
            {
                refreshPasswordGlyphRotate.BeginAnimation(RotateTransform.AngleProperty, null);
                refreshPasswordGlyphRotate.BeginAnimation(RotateTransform.AngleProperty, PathSpinnerAnimation);
            }
            Send("password-list", "refresh");
        }

        private void StopPasswordRefresh()
        {
            if (!passwordRefreshPending)
                return;
            passwordRefreshPending = false;
            if (refreshPasswordGlyphRotate != null)
            {
                refreshPasswordGlyphRotate.BeginAnimation(RotateTransform.AngleProperty, null);
                refreshPasswordGlyphRotate.Angle = 0;
            }
        }

        private void EnterPasswordLibrary()
        {
            // 每次都重新读取：外部密码库可能被其他软件追加了密码。读取期间保留上次的
            // 列表或“正在读取密码库…”，不再把列表区清空，否则看起来像密码库丢了。
            passwordListHint = PasswordListLoadingHint;
            if (!passwordListLoaded)
                RefreshPasswordFilter();
            UpdatePasswordProtectionControls();
            if (passwordPageScroll != null)
                passwordPageScroll.ScrollToTop();
            if (!passwordWritePending)
                Send("password-list");
        }

        private void ChangePasswordProtection(object sender, RoutedEventArgs args)
        {
            bool enabling = passwordProtectionMode.Length == 0;
            if (!passwordViewReady || passwordWritePending || (passwordProtectionToggle.IsChecked == true) != enabling)
                return;
            passwordProtectionToggle.IsChecked = !enabling;
            if (enabling && PasswordLibraryUsesExternalFile())
            {
                if (!ShowConfirmDialog("开启密码库保护",
                    "当前使用外部密码/字典文件（明文保存）。开启密码库保护后会将密码迁入内置加密密码库，并清空「密码 / 字典文件」列表；外部文件本身不会被删除。是否继续？",
                    "迁移并开启"))
                    return;
            }
            Dispatcher.BeginInvoke(new Action(() =>
            {
                if (!IsPasswordLibraryOpen || passwordWritePending)
                    return;
                string password = PromptForVaultPassword(enabling ? "开启密码库保护" : "关闭密码库保护",
                    enabling ? "请牢记解锁密码。忘记后，已加密的密码库无法恢复。" : "关闭后，密码库将以明文保存。请输入解锁密码确认。",
                    enabling ? "开启保护" : "关闭保护", enabling);
                if (password == null)
                    return;
                if (enabling && PasswordLibraryUsesExternalFile())
                {
                    ClearPasswordFilesForInternalVault();
                    passwordWritePending = true;
                    passwordReloadAfterWrite = true;
                    UpdatePasswordProtectionControls();
                    actionsAfterSave.Enqueue(new[] { "password-protection", "ask", password });
                    SaveChanges();
                    return;
                }
                StartPasswordWrite("password-protection", enabling ? "ask" : "", password);
            }));
        }

        private void UnlockPasswordLibrary()
        {
            string password = PromptForVaultPassword("解锁密码库", "", "解锁", false);
            if (password != null)
                StartPasswordWrite("password-unlock", password);
        }

        private string PromptForVaultPassword(string title, string description, string confirm, bool settingPassword)
        {
            var content = new StackPanel();
            if (description.Length != 0)
                content.Children.Add(Hint(description));
            var first = VaultPasswordField(content, "解锁密码");
            var repeated = settingPassword ? VaultPasswordField(content, "确认解锁密码") : null;
            if (!ShowEntryEditor(title, content, first, () =>
            {
                if (string.IsNullOrWhiteSpace(first.Password))
                    return "请输入解锁密码。";
                if (settingPassword && first.Password.Length < 8)
                    return "请设置至少 8 个字符的解锁密码。";
                if (repeated != null && repeated.Password != first.Password)
                    return "两次输入的密码不一致。";
                return null;
            }, confirm))
                return null;
            return first.Password;
        }

        private static PasswordBox VaultPasswordField(Panel content, string label)
        {
            var caption = Text(label);
            caption.Margin = new Thickness(0, content.Children.Count == 0 ? 0 : 10, 0, 0);
            content.Children.Add(caption);
            var input = new PasswordBox { Margin = new Thickness(0, 6, 0, 0), MaxLength = 256 };
            AutomationProperties.SetName(input, label);
            content.Children.Add(input);
            return input;
        }

        private void LoadPasswordList(string[] data)
        {
            var selected = SelectedPasswordCategory;
            var scroll = passwordList.IsLoaded ? PasswordScroll : null;
            double offset = scroll == null ? 0 : scroll.VerticalOffset;
            int categoryCount = int.Parse(data[1], System.Globalization.CultureInfo.InvariantCulture);
            var categories = new List<PasswordCategory>(categoryCount);
            var byId = new Dictionary<string, PasswordCategory> { { "", UncategorizedPasswords } };
            int i = 2;
            for (; i < 2 + categoryCount * 2; i += 2)
            {
                var category = new PasswordCategory(data[i], data[i + 1]);
                categories.Add(category);
                byId.Add(category.Id, category);
            }

            var entries = new List<PasswordEntry>();
            for (; i < data.Length; i += 3)
                entries.Add(new PasswordEntry(data[i], data[i + 1], byId[data[i + 2]]));

            passwordEntries = entries;
            passwordCategories = categories;
            passwordListLoaded = true;
            passwordListHint = PasswordListLoadingHint;
            passwordExportButton.IsEnabled = entries.Count != 0;
            passwordCategoryFilter.ItemsSource = new[] { AllPasswordCategories, UncategorizedPasswords }.Concat(categories).ToArray();
            PasswordCategory restored;
            passwordCategoryFilter.SelectedItem = byId.TryGetValue(selected.Id, out restored) ? restored : AllPasswordCategories;
            RefreshPasswordFilter();
            StopPasswordRefresh();
            UpdatePasswordProtectionControls();
            if (scroll != null && offset > 0 && SelectedPasswordCategory.Id == selected.Id)
                Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(() =>
                {
                    if (SelectedPasswordCategory.Id == selected.Id)
                        scroll.ScrollToVerticalOffset(offset);
                }));
        }

        private void RefreshPasswordFilter()
        {
            var category = SelectedPasswordCategory;
            var visible = category == AllPasswordCategories ? passwordEntries : passwordEntries.Where(row => row.Category == category).ToList();
            passwordList.ItemsSource = visible;
            if (passwordListLoaded)
            {
                passwordCount.Text = string.Format("{0} 条密码", visible.Count);
                emptyPasswordList.Text = category == AllPasswordCategories ? "还没有保存的密码" : "此分类没有密码";
                emptyPasswordList.Visibility = visible.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            }
            else
            {
                // 列表还没送到时不要先显示「还没有保存的密码」，否则看起来像密码库被清空了。
                passwordCount.Text = "";
                emptyPasswordList.Text = passwordListHint;
                emptyPasswordList.Visibility = Visibility.Visible;
            }
            bool custom = category != AllPasswordCategories && category != UncategorizedPasswords;
            renamePasswordCategory.IsEnabled = custom;
            deletePasswordCategory.IsEnabled = custom && visible.Count == 0;
            deletePasswordCategory.ToolTip = custom ? "只有空分类可以删除。" : "请选择自行创建的分类。";
            var scroll = PasswordScroll;
            if (scroll != null)
                scroll.ScrollToTop();
            SchedulePasswordPageHeightUpdate();
        }

        private void SchedulePasswordPageHeightUpdate()
        {
            if (passwordPageBody == null)
                return;
            Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(UpdatePasswordPageHeight));
        }

        // The password page has its own scroll viewer. The list card below the settings
        // keeps a bounded viewport for 5 to 10 rows.
        private void UpdatePasswordPageHeight()
        {
            var page = passwordPageBody;
            if (page == null)
                return;
            double optionsHeight = passwordOptions == null
                ? 0 : passwordOptions.ActualHeight + passwordOptions.Margin.Top + passwordOptions.Margin.Bottom;
            int rows = passwordListCard.Visibility == Visibility.Visible
                ? Math.Min(Math.Max(passwordList.Items.Count, PasswordListMinimumVisibleRows), PasswordListMaximumVisibleRows)
                : 1;
            if (rows < 1)
                rows = 1;
            double listHeight = PasswordListChromeHeight() + rows * PasswordListRowHeight + PasswordListHeightSafety;
            if (passwordListArea != null && Math.Abs(passwordListArea.Height - listHeight) > 0.5)
                passwordListArea.Height = listHeight;
            double minimum = PasswordPageMinimumContentHeight;
            if (optionsHeight > 0)
                minimum = Math.Max(minimum, listHeight + optionsHeight);
            double viewport = passwordPageScroll == null ? 0 : passwordPageScroll.ViewportHeight;
            double height = Math.Max(viewport, minimum);
            if (double.IsNaN(page.Height) || Math.Abs(page.Height - height) > 0.5)
                page.Height = height;
        }

        private double PasswordListChromeHeight()
        {
            if (passwordListToolbar == null || passwordListCategoryBar == null)
                return PasswordListChromeFallbackHeight;
            double toolbar = passwordListToolbar.ActualHeight;
            double categoryBar = passwordListCategoryBar.ActualHeight;
            if (toolbar <= 0 || categoryBar <= 0)
                return PasswordListChromeFallbackHeight;
            // Toolbar and category bar margins, the list body's top divider and the card border.
            return toolbar + passwordListToolbar.Margin.Top + passwordListToolbar.Margin.Bottom +
                categoryBar + passwordListCategoryBar.Margin.Top + passwordListCategoryBar.Margin.Bottom + 3;
        }

        private void PasswordRowAction(object sender, RoutedEventArgs args)
        {
            var button = args.OriginalSource as Button;
            var entry = button == null ? null : button.DataContext as PasswordEntry;
            if (entry == null || passwordWritePending)
                return;
            if (Equals(button.Tag, "delete"))
                StartPasswordWrite("password-change", "delete", entry.Value);
            else if (Equals(button.Tag, "edit"))
                EditPassword(entry);
            args.Handled = true;
        }

        private static ComboBox PasswordCategorySelector(string automationName)
        {
            var selector = new ComboBox {
                ItemTemplate = (DataTemplate)Application.Current.FindResource("PasswordCategoryLabel")
            };
            TextSearch.SetTextPath(selector, "Name");
            AutomationProperties.SetName(selector, automationName);
            return selector;
        }

        private void EditPassword(PasswordEntry entry)
        {
            bool adding = entry == null;
            if (adding && passwordEntries.Count >= 2000)
            {
                SettingsMessageDialog.Info(this, Localization.T("密码库"),
                    Localization.T("密码库已达到 2000 条。请先删除一条再新增。"));
                return;
            }

            var content = new StackPanel();
            var input = EntryField(content, "密码", adding ? "" : entry.Value);
            var initialCategory = adding ? SelectedPasswordCategory : entry.Category;
            var categoryLabel = Text("分类");
            categoryLabel.Margin = new Thickness(0, 10, 0, 0);
            content.Children.Add(categoryLabel);
            var category = PasswordCategorySelector("密码所属分类");
            category.Margin = new Thickness(0, 6, 0, 0);
            category.ItemsSource = new[] { UncategorizedPasswords }.Concat(passwordCategories).ToArray();
            category.SelectedItem = initialCategory == AllPasswordCategories ? UncategorizedPasswords : initialCategory;
            content.Children.Add(category);
            if (!ShowEntryEditor(adding ? "新增密码" : "修改密码", content, input, () =>
            {
                string value = input.Text;
                if (string.IsNullOrWhiteSpace(value) || value.Length > 256 || value.IndexOfAny(new[] { '\r', '\n' }) >= 0)
                    return "请输入一行密码，长度为 1 到 256 个字符。";
                if ((entry == null || entry.Value != value) &&
                    passwordEntries.Any(row => row != entry && row.Value == value))
                    return "密码库里已经有这条密码。";
                return null;
            }))
                return;
            var selected = (PasswordCategory)category.SelectedItem;
            if (adding)
                StartPasswordWrite("password-change", "add", input.Text, selected.Id);
            else if (input.Text != entry.Value || selected.Id != entry.Category.Id)
                StartPasswordWrite("password-change", "replace", entry.Value, input.Text, selected.Id);
        }

        private void EditPasswordCategory(PasswordCategory category)
        {
            var content = new StackPanel();
            var input = EntryField(content, "分类名称", category == null ? "" : category.Name);
            if (!ShowEntryEditor(category == null ? "新增分类" : "重命名分类", content, input, () =>
            {
                string name = input.Text.Trim();
                if (name.Length == 0 || name.Length > 40 || name.Any(char.IsControl))
                    return "请输入 1 到 40 个字符的分类名称。";
                if (string.Equals(name, AllPasswordCategories.Name) || string.Equals(name, UncategorizedPasswords.Name) ||
                    passwordCategories.Any(item => (category == null || item.Id != category.Id) &&
                        string.Equals(item.Name, name, StringComparison.OrdinalIgnoreCase)))
                    return "这个分类名称已被使用。";
                return null;
            }))
                return;

            string value = input.Text.Trim();
            if (category == null)
                StartPasswordWrite("password-category-change", "add", value);
            else if (value != category.Name)
                StartPasswordWrite("password-category-change", "rename", category.Id, value);
        }

        private void DeletePasswordCategory()
        {
            var category = SelectedPasswordCategory;
            if (!deletePasswordCategory.IsEnabled)
                return;
            if (SettingsMessageDialog.Confirm(this, Localization.T("删除分类"),
                Localization.T("删除空分类「") + category.Name + Localization.T("」？"), Localization.T("删除")))
                StartPasswordWrite("password-category-change", "delete", category.Id);
        }

        private void ImportPasswords()
        {
            var file = new OpenFileDialog {
                Title = Localization.T("选择要导入的密码文件"),
                Filter = Localization.T("密码列表、字典或旧版配置|*.txt;*.dic;*.lst;*.ini|所有文件|*.*")
            };
            if (file.ShowDialog(this) == true)
                StartPasswordWrite("import", file.FileName);
        }

        private void ExportPasswords()
        {
            var file = new SaveFileDialog {
                Title = Localization.T("导出密码字典表"), Filter = Localization.T("密码字典表|*.txt;*.dic;*.lst|所有文件|*.*"),
                FileName = Localization.T("SmartZip-密码字典.txt"), DefaultExt = ".txt", AddExtension = true, CheckPathExists = true
            };
            if (file.ShowDialog(this) == true)
                Send("export-passwords", file.FileName);
        }

        private void StartPasswordWrite(params string[] values)
        {
            passwordWritePending = true;
            UpdatePasswordProtectionControls();
            Send(values);
        }

        private void CompletePasswordWrite()
        {
            passwordWritePending = false;
            UpdatePasswordProtectionControls();
            if (passwordReloadAfterWrite && IsPasswordLibraryOpen)
                Send("password-list");
            passwordReloadAfterWrite = false;
            SaveChanges();
        }

        private sealed class PasswordEntry
        {
            public string Value { get; private set; }
            public string Uses { get; private set; }
            public string CategoryName { get { return Category.Name; } }
            internal PasswordCategory Category { get; private set; }

            internal PasswordEntry(string value, string uses, PasswordCategory category)
            {
                Value = value;
                Uses = "使用 " + uses + " 次";
                Category = category;
            }
        }

        private sealed class PasswordCategory
        {
            public string Id { get; private set; }
            public string Name { get; private set; }

            internal PasswordCategory(string id, string name)
            {
                Id = id;
                Name = name;
            }
        }
        private FrameworkElement PasswordProbeMasterCard(CheckBox toggle, FrameworkElement[] children, string automationName, string tip)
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
            cardContent.Children.Add(new Border { Padding = new Thickness(13, 6, 13, 6), Child = line });
            var subHost = new Grid { ClipToBounds = true, Height = 0, Visibility = Visibility.Collapsed };
            var divider = new Border { BorderThickness = new Thickness(0, 1, 0, 0) };
            divider.SetResourceReference(Border.BorderBrushProperty, "Line");
            var body = new StackPanel();
            foreach (var child in children)
                body.Children.Add(child);
            divider.Child = body;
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
            header.IsChecked = true;
            arrow.Data = Geometry.Parse("M 0,5 L 5,0 L 10,5");
            subHost.Visibility = Visibility.Visible;
            subHost.Height = double.NaN;
            return card;
        }

        private FrameworkElement PasswordFilesField(string description)
        {
            var panel = new StackPanel();
            var header = new Grid { Margin = new Thickness(13, 9, 13, 3) };
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var label = Text("密码文件", 14, FontWeights.Medium);
            label.VerticalAlignment = VerticalAlignment.Center;
            AutomationProperties.SetName(label, "密码文件");
            header.Children.Add(label);
            var pick = Button("选择文件", AddPasswordFileFromPicker, "选择一个密码文件或字典文件并添加到列表。");
            pick.Margin = new Thickness(6, 0, 0, 0);
            AutomationProperties.SetName(pick, PasswordFilesLabel + " · 选择文件");
            Grid.SetColumn(pick, 1);
            header.Children.Add(pick);
            var add = Button("添加", AddEmptyPasswordFile, "添加一条空路径，可手动输入或粘贴文件路径。");
            add.Margin = new Thickness(6, 0, 0, 0);
            AutomationProperties.SetName(add, PasswordFilesLabel + " · 添加");
            Grid.SetColumn(add, 2);
            header.Children.Add(add);
            panel.Children.Add(header);
            var hint = SettingDescription(description);
            hint.Margin = new Thickness(13, 0, 13, 6);
            panel.Children.Add(hint);
            panel.Children.Add(passwordFileRows);
            AddPasswordFileRow("");
            return panel;
        }

        private PasswordFileRow AddPasswordFileRow(string value)
        {
            var input = new TextBox { Text = NormalizePathText(value ?? "") };
            AutomationProperties.SetName(input, PasswordFilesLabel);
            var row = new PasswordFileRow { Input = input };
            var view = new DockPanel();
            var remove = Button("删除", () => RemovePasswordFileRow(row), "从列表中移除该文件。");
            remove.Margin = new Thickness(6, 0, 0, 0);
            AutomationProperties.SetName(remove, "删除密码文件");
            Action syncRemove = () => remove.Visibility = NormalizePathText(input.Text).Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            syncRemove();
            DockPanel.SetDock(remove, Dock.Right);
            view.Children.Add(remove);
            var status = PathStatus(PasswordFilesKey, PasswordFilesLabel, input);
            DockPanel.SetDock(status, Dock.Right);
            view.Children.Add(status);
            view.Children.Add(input);
            var border = new Border { Padding = new Thickness(13, 6, 13, 6), Child = view };
            border.SetResourceReference(Border.BorderBrushProperty, "Line");
            row.View = border;
            passwordFileEntries.Add(row);
            passwordFileRows.Children.Add(border);
            UpdatePasswordFileDividers();
            input.TextChanged += (sender, args) => { syncRemove(); UpdatePasswordProtectionControls(); ScheduleSave(); };
            return row;
        }

        private void RemovePasswordFileRow(PasswordFileRow row)
        {
            if (!passwordFileEntries.Contains(row))
                return;
            foreach (var state in pathChecks.FindAll(state => state.Input == row.Input))
                state.Timer.Stop();
            pathChecks.RemoveAll(state => state.Input == row.Input);
            passwordFileEntries.Remove(row);
            passwordFileRows.Children.Remove(row.View);
            if (passwordFileEntries.Count == 0)
                AddPasswordFileRow("");
            UpdatePasswordFileDividers();
            UpdatePasswordProtectionControls();
            ScheduleSave();
        }

        private void UpdatePasswordFileDividers()
        {
            foreach (var row in passwordFileEntries)
            {
                var border = row.View as Border;
                if (border == null)
                    continue;
                border.BorderThickness = new Thickness(0, 1, 0, 0);
            }
        }

        private void AddEmptyPasswordFile()
        {
            var row = AddPasswordFileRow("");
            Dispatcher.BeginInvoke(new Action(() => row.Input.Focus()));
            ScheduleSave();
        }

        private void AddPasswordFileFromPicker()
        {
            var dialog = new OpenFileDialog {
                Title = Localization.T("选择密码文件或字典文件"),
                Filter = "密码/字典文件|*.txt;*.dic;*.lst;*.dict;*.pass|所有文件|*.*",
                CheckFileExists = true,
                Multiselect = false
            };
            string current = "";
            var last = passwordFileEntries.LastOrDefault(row => NormalizePathText(row.Input.Text).Length > 0);
            if (last != null)
            {
                current = Environment.ExpandEnvironmentVariables(
                    NormalizePathText(last.Input.Text).Replace("%SmartZipDir%", parentFolder ?? ""));
                try { if (System.IO.File.Exists(current)) dialog.FileName = current; } catch { }
            }
            if (dialog.ShowDialog(this) != true)
                return;
            string path = NormalizePathText(dialog.FileName);
            if (path.Length == 0)
                return;
            PasswordFileRow duplicate = passwordFileEntries.FirstOrDefault(row =>
                string.Equals(NormalizePathText(row.Input.Text), path, StringComparison.OrdinalIgnoreCase));
            if (duplicate != null)
            {
                duplicate.Input.Focus();
                duplicate.Input.SelectAll();
                return;
            }
            PasswordFileRow empty = passwordFileEntries.FirstOrDefault(row => NormalizePathText(row.Input.Text).Length == 0);
            if (empty != null)
            {
                empty.Input.Text = path;
                empty.Input.Focus();
                empty.Input.CaretIndex = empty.Input.Text.Length;
            }
            else
            {
                var added = AddPasswordFileRow(path);
                added.Input.Focus();
            }
            UpdatePasswordProtectionControls();
            ScheduleSave();
        }

        private void LoadPasswordFiles(string[] data)
        {
            foreach (var row in passwordFileEntries.ToArray())
            {
                foreach (var state in pathChecks.FindAll(state => state.Input == row.Input))
                    state.Timer.Stop();
                pathChecks.RemoveAll(state => state.Input == row.Input);
                passwordFileRows.Children.Remove(row.View);
            }
            passwordFileEntries.Clear();
            var saved = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 2; i < data.Length; i += 2)
            {
                string value = NormalizePathText(data[i] ?? "");
                if (value.Length == 0 || !seen.Add(value))
                    continue;
                saved.Add(value);
                AddPasswordFileRow(value);
            }
            if (passwordFileEntries.Count == 0)
                AddPasswordFileRow("");
            UpdatePasswordFileDividers();
            savedPasswordFiles = saved.ToArray();
            UpdatePasswordProtectionControls();
        }

        private string[] CollectPasswordFiles()
        {
            var values = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var row in passwordFileEntries)
            {
                NormalizePathInput(row.Input);
                string value = NormalizePathText(row.Input.Text);
                if (value.Length == 0 || !seen.Add(value))
                    continue;
                values.Add(value);
            }
            return values.ToArray();
        }

    }
}
