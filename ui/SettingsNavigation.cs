using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shell;
using System.Windows.Threading;
using Microsoft.Win32;

namespace SmartZip.Settings
{
    internal sealed partial class SettingsWindow
    {
        private readonly Dictionary<SettingsPage, Button> navigationItems = new Dictionary<SettingsPage, Button>();
        private readonly Dictionary<SettingsPage, TextBlock> navigationGlyphs = new Dictionary<SettingsPage, TextBlock>();
        private readonly Dictionary<string, Expander> navigationGroups = new Dictionary<string, Expander>();
        private SettingsPage activePage;
        private readonly TextBlock homeVersion = Text("当前版本", 16, FontWeights.Medium);
        private readonly TextBox settingsSearch = new TextBox();
        private readonly ListBox searchResults = new ListBox();
        private readonly Popup searchPopup = new Popup();
        private readonly List<SearchEntry> searchIndex = new List<SearchEntry>();

        private void AddNavigation(Grid shell)
        {
            var links = new StackPanel();
            var footerLinks = new StackPanel { Margin = new Thickness(0, 4, 0, 4) };
            var nav = new ScrollViewer {
                Content = links,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
            };
            var sidebar = new Grid { Margin = new Thickness(6, 2, 4, 5) };
            AutomationProperties.SetName(sidebar, "设置页面");
            sidebar.RowDefinitions.Add(new RowDefinition());
            sidebar.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            sidebar.Children.Add(nav);
            Grid.SetRow(footerLinks, 1);
            sidebar.Children.Add(footerLinks);
            foreach (var group in pages.GroupBy(page => page.Group))
            {
                bool standalone = group.Key.Length == 0;
                var children = standalone ? links : new StackPanel();
                if (!standalone)
                {
                    TextBlock groupIcon;
                    var expander = new Expander {
                        Header = NavigationLabel(group.Key, group.First().Glyph, out groupIcon),
                        Content = children, IsExpanded = group.Key == "解压设置" || group.Key == "压缩"
                    };
                    expander.Style = (Style)Application.Current.FindResource("NavigationGroup");
                    AutomationProperties.SetName(expander, group.Key);
                    navigationGroups.Add(group.Key, expander);
                    links.Children.Add(expander);
                }
                foreach (var page in group)
                {
                    TextBlock icon = null;
                    var item = new Button {
                        Content = standalone ? NavigationLabel(page.Title, page.Glyph, out icon) : Text(page.Title),
                        Padding = standalone ? new Thickness(12, 6, 9, 6) : new Thickness(38, 6, 9, 6),
                        Style = (Style)Application.Current.FindResource("NavigationItem")
                    };
                    item.Click += (sender, args) => SelectPage(page);
                    AutomationProperties.SetName(item, page.Title);
                    navigationItems.Add(page, item);
                    if (icon != null)
                        navigationGlyphs[page] = icon;
                    (page.IsSidebarFooter ? footerLinks : children).Children.Add(item);
                }
            }
            TextBlock feedbackIcon;
            var feedback = new Button {
                Content = NavigationLabel("提供反馈", "\uE939", out feedbackIcon),
                Padding = new Thickness(12, 6, 9, 6),
                Style = (Style)Application.Current.FindResource("NavigationItem")
            };
            feedback.Click += (sender, args) => Send("open", "feedback");
            AutomationProperties.SetName(feedback, "提供反馈");
            footerLinks.Children.Insert(1, feedback);

            Grid.SetRow(sidebar, 1);
            shell.Children.Add(sidebar);
            SelectPage(pages[0]);
        }

        private static FrameworkElement NavigationLabel(string name, string glyph, out TextBlock icon)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            icon = Glyph(glyph, 16, "NavIcon");
            row.Children.Add(icon);
            var label = Text(name);
            label.Margin = new Thickness(10, 0, 0, 0);
            row.Children.Add(label);
            return row;
        }

        private Image CreateBrandIcon(double size)
        {
            var image = new Image {
                Width = size, Height = size, Stretch = Stretch.Uniform,
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                Source = brandIcon.Frames.OrderBy(frame => Math.Abs(frame.PixelWidth - size * 2)).First()
            };
            RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
            return image;
        }

        private void SelectPage(SettingsPage page)
        {
            if (page.Group.Length > 0)
                navigationGroups[page.Group].IsExpanded = true;
            if (activePage == page)
                return;
            if (settingsReady && IsPasswordLibraryOpen)
                LeavePasswordLibrary();
            if (activePage != null)
            {
                navigationItems[activePage].Tag = false;
                SetNavigationGlyph(activePage, false);
            }
            activePage = page;
            navigationItems[page].Tag = true;
            SetNavigationGlyph(page, true);
            pageHost.Children.Clear();
            pageHost.Children.Add(page.Content);
            if (settingsReady && IsPasswordLibraryOpen)
                EnterPasswordLibrary();
        }

        // 导航图标跟随选中态换色：暗色下选中纯白、未选中浅灰（亮色两者都是原来的深蓝）。
        private void SetNavigationGlyph(SettingsPage page, bool selected)
        {
            TextBlock glyph;
            if (navigationGlyphs.TryGetValue(page, out glyph))
                glyph.SetResourceReference(TextBlock.ForegroundProperty, selected ? "NavIconSelected" : "NavIcon");
        }

        private void AddTitleBar(Grid shell)
        {
            var title = new Grid { Height = 46, Background = Brushes.Transparent };
            title.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(166) });
            title.ColumnDefinitions.Add(new ColumnDefinition());
            title.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var brand = new StackPanel {
                Orientation = Orientation.Horizontal, Margin = new Thickness(15, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center
            };
            brand.Children.Add(CreateBrandIcon(20));
            var brandTitle = Text(Title);
            brandTitle.Margin = new Thickness(8, 0, 0, 0);
            brandTitle.VerticalAlignment = VerticalAlignment.Center;
            brand.Children.Add(brandTitle);
            title.Children.Add(brand);

            var search = BuildSettingsSearch();
            Grid.SetColumn(search, 1);
            WindowChrome.SetIsHitTestVisibleInChrome(search, true);
            title.Children.Add(search);

            var commands = new StackPanel { Orientation = Orientation.Horizontal };
            var appearance = CreateAppearanceSwitch();
            WindowChrome.SetIsHitTestVisibleInChrome(appearance, true);
            commands.Children.Add(appearance);
            commands.Children.Add(CaptionButton("最小化", "\uE921", () => SystemCommands.MinimizeWindow(this)));
            var maximize = CaptionButton("最大化", "\uE922", () =>
            {
                if (WindowState == WindowState.Maximized)
                    SystemCommands.RestoreWindow(this);
                else
                    SystemCommands.MaximizeWindow(this);
            });
            StateChanged += (sender, args) =>
            {
                bool maximized = WindowState == WindowState.Maximized;
                ((TextBlock)maximize.Content).Text = maximized ? "\uE923" : "\uE922";
                AutomationProperties.SetName(maximize, maximized ? "还原" : "最大化");
            };
            commands.Children.Add(maximize);
            var close = CaptionButton("关闭", "\uE8BB", () => SystemCommands.CloseWindow(this));
            close.Style = (Style)Application.Current.FindResource("CaptionClose");
            commands.Children.Add(close);
            Grid.SetColumn(commands, 2);
            WindowChrome.SetIsHitTestVisibleInChrome(commands, true);
            title.Children.Add(commands);
            Grid.SetColumnSpan(title, 2);
            shell.Children.Add(title);
        }

        private static Button CaptionButton(string name, string glyph, Action action)
        {
            var icon = Glyph(glyph, 10, "Ink");
            icon.ClearValue(TextBlock.ForegroundProperty);
            var button = new Button { Content = icon, Style = (Style)Application.Current.FindResource("CaptionButton") };
            button.Click += (sender, args) => action();
            AutomationProperties.SetName(button, name);
            return button;
        }

        private FrameworkElement BuildHome()
        {
            var chooser = Button("选择文件", () =>
            {
                var dialog = new OpenFileDialog { Title = Localization.T("选择要解压的文件"), Multiselect = true };
                if (dialog.ShowDialog(this) == true)
                    SendAfterSaving(new[] { "drop" }.Concat(dialog.FileNames).ToArray());
            });
            chooser.Style = (Style)Application.Current.FindResource("PrimaryButton");
            chooser.VerticalAlignment = VerticalAlignment.Center;
            chooser.Margin = new Thickness(12, 0, 0, 0);
            var intro = new DockPanel();
            DockPanel.SetDock(chooser, Dock.Right);
            intro.Children.Add(chooser);
            var badge = new Border {
                Width = 54, Height = 54, CornerRadius = new CornerRadius(10),
                Margin = new Thickness(0, 0, 14, 0), Child = CreateBrandIcon(36)
            };
            badge.SetResourceReference(Border.BackgroundProperty, "BadgeFill");
            DockPanel.SetDock(badge, Dock.Left);
            intro.Children.Add(badge);
            var introText = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            introText.Children.Add(Text("智能解压", 19, FontWeights.Medium));
            introText.Children.Add(Hint("拖入压缩包，或选择文件开始解压。"));
            intro.Children.Add(introText);
            var hero = Card(intro);
            hero.Padding = new Thickness(15);
            hero.Margin = new Thickness(0, 0, 0, 13);

            var display = Card(SettingRows(fields["compactSettings"]));
            display.Margin = new Thickness(0, 0, 0, 13);

            var quickLinks = new UniformGrid { Columns = 3, Margin = new Thickness(6, 2, 6, 8) };
            var shortcuts = pages.Where(page => !page.IsSidebarFooter).GroupBy(page => page.Group)
                .Select(group => group.First()).Concat(pages.Where(page => page.Title == "密码库" || page.Title == TaskPageTitle));
            foreach (var page in shortcuts)
            {
                var tile = new StackPanel();
                tile.Children.Add(Glyph(page.Glyph, 25, "IconAccent"));
                var label = Text(page.Title, 13);
                label.TextAlignment = TextAlignment.Center;
                label.Margin = new Thickness(0, 7, 0, 0);
                tile.Children.Add(label);
                var shortcut = Button(page.Title, () => SelectPage(page));
                shortcut.Style = (Style)Application.Current.FindResource("QuickButton");
                shortcut.Content = tile;
                shortcut.Margin = new Thickness(2);
                AutomationProperties.SetName(shortcut, "打开" + page.Title);
                quickLinks.Children.Add(shortcut);
            }
            var quick = Section("快速访问", quickLinks);
            var toggles = Section("常用设置",
                LinkedToggle("resultNotify", "查看处理结果与失败原因。"),
                LinkedToggle("openFolderAfter", "打开解压或复制后的文件夹。"),
                LinkedToggle("copyTo", "将解压结果复制到指定目录。"),
                LinkedToggle("nesting", "自动继续解压内层或结果文件夹顶层的压缩包。"));

            var cards = new Grid();
            cards.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            cards.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var toolsColumn = new ColumnDefinition { Width = new GridLength(3, GridUnitType.Star) };
            var switchesColumn = new ColumnDefinition { Width = new GridLength(2, GridUnitType.Star) };
            cards.ColumnDefinitions.Add(toolsColumn);
            cards.ColumnDefinitions.Add(switchesColumn);
            cards.Children.Add(quick);
            cards.Children.Add(toggles);
            Action<bool> arrange = wide =>
            {
                switchesColumn.Width = wide ? new GridLength(2, GridUnitType.Star) : new GridLength(0);
                Grid.SetColumn(toggles, wide ? 1 : 0);
                Grid.SetRow(toggles, wide ? 0 : 1);
                quick.Margin = new Thickness(0, 0, wide ? 10 : 0, 13);
            };
            arrange(false);
            cards.SizeChanged += (sender, args) =>
            {
                if ((args.PreviousSize.Width >= 625) != (args.NewSize.Width >= 625))
                    arrange(args.NewSize.Width >= 625);
            };
            return ScrollablePage("主页", BuildHomeVersion(), hero, display, cards);
        }

        private FrameworkElement BuildHomeVersion()
        {
            homeUpdateStatus = Hint("尚未检查更新");
            homeUpdateButton = Button("检查更新", () =>
            {
                if (updateAvailable)
                    SendAfterSaving("install-update");
                else
                    Send("check-update");
            });
            homeUpdateButton.VerticalAlignment = VerticalAlignment.Center;

            var actions = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            actions.Children.Add(homeUpdateButton);
            actions.Children.Add(Button("导入配置", ImportConfiguration));
            actions.Children.Add(Button("导出配置", ExportConfiguration, "备份设置、规则和密码库。未启用保护的密码库以明文备份。"));

            var versionInfo = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            versionInfo.Children.Add(homeVersion);
            versionInfo.Children.Add(homeUpdateStatus);
            var row = new DockPanel();
            DockPanel.SetDock(actions, Dock.Right);
            row.Children.Add(actions);
            row.Children.Add(versionInfo);
            var content = new StackPanel();
            content.Children.Add(row);
            var divider = new Border { BorderThickness = new Thickness(0, 1, 0, 0), Margin = new Thickness(0, 10, 0, 9) };
            divider.SetResourceReference(Border.BorderBrushProperty, "Line");
            content.Children.Add(divider);
            content.Children.Add(BuildArcFlowNotice());
            var card = Card(content);
            card.Padding = new Thickness(15, 10, 15, 10);
            card.Margin = new Thickness(0, 0, 0, 13);
            return card;
        }

        private FrameworkElement BuildArcFlowNotice()
        {
            var notice = new StackPanel();
            var download = Button("前往 ArcFlow 仓库下载", () => Send("open", "arcflow"),
                "打开 https://github.com/HeathCHEN/ArcFlow，查看 ArcFlow 1.0.0 的重构、修复与新增内容并下载最新版本。");
            download.Style = (Style)Application.Current.FindResource("PrimaryButton");
            download.VerticalAlignment = VerticalAlignment.Center;

            var header = new DockPanel();
            DockPanel.SetDock(download, Dock.Right);
            header.Children.Add(download);
            var title = Text("SmartZip 已停止维护，项目已迁移到 ArcFlow 1.0.0", 15, FontWeights.Medium);
            title.VerticalAlignment = VerticalAlignment.Center;
            title.Margin = new Thickness(0, 0, 10, 0);
            header.Children.Add(title);
            notice.Children.Add(header);

            notice.Children.Add(ArcFlowBullet("重构：纯 C# / .NET Framework 4.8 WPF 重写，运行时不再依赖 AutoHotkey；任务、帧、扫描、密码会话、缓存和监视状态按上下文隔离，不再使用全局可变静态状态。"));
            notice.Children.Add(ArcFlowBullet("修复与增强：汇总 SmartZip 4.15~4.16 的全部更新，包括全局解压互斥锁、改名规则后置到最终产物、默认改名规则清空与安全迁移、7-Zip 警告自动关闭、「原名.解压中」标记开关、分卷快速识别和预览缓存加固等。"));
            notice.Children.Add(ArcFlowBullet("新增核心：统一检测与无头命令（list / detect / plan / info）、下载监视实时化与多目录支持、中英双语界面、下载监视系统通知、预览密码复制和独立预览宿主等。"));
            notice.Children.Add(ArcFlowBullet("兼容：可继续读取 SmartZip 的 INI 配置、旧日志/占位符/注册表标记，命令行参数与结果 JSON 保持兼容。"));
            return notice;
        }

        private static FrameworkElement ArcFlowBullet(string text)
        {
            var row = new DockPanel { Margin = new Thickness(0, 7, 0, 0) };
            var marker = Hint("•");
            marker.Margin = new Thickness(0, 0, 8, 0);
            marker.VerticalAlignment = VerticalAlignment.Top;
            DockPanel.SetDock(marker, Dock.Left);
            row.Children.Add(marker);
            row.Children.Add(Text(text, 13));
            return row;
        }

        private FrameworkElement LinkedToggle(string key, string description)
        {
            var source = fields[key];
            var check = CreateToggle(AutomationProperties.GetName(source), description);
            check.SetBinding(ToggleButton.IsCheckedProperty, new Binding("IsChecked") {
                Source = source, Mode = BindingMode.TwoWay, UpdateSourceTrigger = UpdateSourceTrigger.PropertyChanged
            });
            return check;
        }

        private FrameworkElement BuildSettingsSearch()
        {
            var targets = new HashSet<FrameworkElement>(fields.Values.Cast<FrameworkElement>());
            for (int i = 1; i < pages.Count; i++)
            {
                searchIndex.Add(new SearchEntry(pages[i].Title, i, null,
                    pages[i].Title == "新增内容" ? "更新说明 版本历史" : ""));
                IndexSettings(pages[i].Content, i, targets);
            }

            var searchFrame = new Grid { MaxWidth = 475, Margin = new Thickness(8, 0, 15, 0), VerticalAlignment = VerticalAlignment.Center };
            AutomationProperties.SetName(settingsSearch, "搜索设置");
            settingsSearch.Padding = new Thickness(11, 4, 32, 4);
            searchFrame.Children.Add(settingsSearch);
            var placeholder = Hint("搜索设置");
            placeholder.IsHitTestVisible = false;
            placeholder.VerticalAlignment = VerticalAlignment.Center;
            placeholder.Margin = new Thickness(12, 0, 0, 0);
            searchFrame.Children.Add(placeholder);
            var icon = Glyph("\uE721", 14, "Muted");
            icon.IsHitTestVisible = false;
            icon.HorizontalAlignment = HorizontalAlignment.Right;
            icon.Margin = new Thickness(0, 0, 11, 0);
            searchFrame.Children.Add(icon);

            searchResults.MaxHeight = 282;
            searchResults.BorderThickness = new Thickness(0);
            searchResults.Background = Brushes.Transparent;
            // 结果列表只用来显示和鼠标选择；不要让它夺走搜索框的键盘焦点，
            // 否则输入第二个字后焦点会跑到列表里，搜索框就再也收不到按键。
            searchResults.Focusable = false;
            searchResults.IsTabStop = false;
            AutomationProperties.SetName(searchResults, "设置搜索结果");
            // 搜索建议是独立 Popup，不能用半透明的 Card/Surface，否则会透出窗口正文。
            var popupContent = Card(searchResults, "PopupFill");
            popupContent.SetResourceReference(Border.BorderBrushProperty, "PopupBorder");
            popupContent.Effect = (Effect)Application.Current.FindResource("PopupShadow");
            popupContent.SetBinding(FrameworkElement.WidthProperty, new Binding("ActualWidth") { Source = searchFrame });
            searchPopup.AllowsTransparency = true;
            searchPopup.Placement = PlacementMode.Bottom;
            searchPopup.PlacementTarget = searchFrame;
            searchPopup.VerticalOffset = 4;
            searchPopup.Child = popupContent;
            searchFrame.Children.Add(searchPopup);
            settingsSearch.TextChanged += (sender, args) =>
            {
                placeholder.Visibility = settingsSearch.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
                RefreshSearch();
            };
            settingsSearch.GotKeyboardFocus += (sender, args) => RefreshSearch();
            settingsSearch.PreviewKeyDown += SearchKeyDown;
            searchResults.PreviewKeyDown += SearchKeyDown;
            searchResults.MouseLeftButtonUp += (sender, args) =>
            {
                if (ItemsControl.ContainerFromElement(searchResults, args.OriginalSource as DependencyObject) is ListBoxItem)
                    OpenSearchResult();
            };
            PreviewMouseDown += (sender, args) =>
            {
                // 点结果列表时不要先把弹层关掉，否则 MouseUp 里的跳转会丢失。
                if (!searchFrame.IsMouseOver && !searchResults.IsMouseOver)
                    searchPopup.IsOpen = false;
            };
            PreviewKeyDown += (sender, args) =>
            {
                if (args.Key == Key.F && Keyboard.Modifiers == ModifierKeys.Control)
                {
                    settingsSearch.Focus();
                    settingsSearch.SelectAll();
                    args.Handled = true;
                }
            };
            Deactivated += (sender, args) => searchPopup.IsOpen = false;
            return searchFrame;
        }

        private void IndexSettings(FrameworkElement element, int page, HashSet<FrameworkElement> targets)
        {
            string label = AutomationProperties.GetName(element);
            if (!string.IsNullOrEmpty(label) && (targets.Contains(element) || Equals(element.Tag, "section")))
                searchIndex.Add(new SearchEntry(label, page, element,
                    AutomationProperties.GetHelpText(element) + " " + (element.ToolTip as string ?? "")));
            foreach (var child in LogicalTreeHelper.GetChildren(element).OfType<FrameworkElement>())
                IndexSettings(child, page, targets);
        }

        private string LocalizedSearchLabel(SearchEntry entry)
        {
            if (entry.Target != null)
            {
                string name = AutomationProperties.GetName(entry.Target);
                if (!string.IsNullOrEmpty(name))
                    return name;
            }
            return Localization.T(entry.Label);
        }

        private string LocalizedSearchHint(SearchEntry entry)
        {
            if (entry.Target != null)
            {
                string help = AutomationProperties.GetHelpText(entry.Target) ?? "";
                string tip = entry.Target.ToolTip as string ?? "";
                if (help.Length > 0 || tip.Length > 0)
                    return help + " " + tip;
            }
            return Localization.T(entry.Hint);
        }

        private void RefreshSearch()
        {
            string query = settingsSearch.Text.Trim();
            searchResults.Items.Clear();
            if (query.Length == 0)
            {
                searchPopup.IsOpen = false;
                return;
            }
            var terms = query.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            var matches = searchIndex
                .Where(entry => terms.All(term => (LocalizedSearchLabel(entry) + " " + Localization.T(pages[entry.Page].Title) + " " + LocalizedSearchHint(entry))
                    .IndexOf(term, StringComparison.OrdinalIgnoreCase) >= 0))
                .OrderByDescending(entry => LocalizedSearchLabel(entry).StartsWith(query, StringComparison.OrdinalIgnoreCase))
                .Take(8);
            foreach (var match in matches)
            {
                var text = new DockPanel();
                string label = LocalizedSearchLabel(match);
                if (match.Target != null)
                {
                    var pageTag = Hint(Localization.T(pages[match.Page].Title));
                    pageTag.Margin = new Thickness(8, 0, 0, 0);
                    DockPanel.SetDock(pageTag, Dock.Right);
                    text.Children.Add(pageTag);
                }
                text.Children.Add(Text(label));
                var result = new ListBoxItem { Content = text, Tag = match };
                AutomationProperties.SetName(result, label);
                searchResults.Items.Add(result);
            }
            if (searchResults.Items.Count == 0)
            {
                var notice = Hint(Localization.T("没有找到匹配的设置"));
                notice.Margin = new Thickness(12, 8, 12, 8);
                searchResults.Items.Add(new ListBoxItem { Content = notice, IsEnabled = false });
            }
            else
                searchResults.SelectedIndex = 0;
            searchPopup.IsOpen = true;
            if (!settingsSearch.IsKeyboardFocusWithin)
                settingsSearch.Focus();
        }

        private void SearchKeyDown(object sender, KeyEventArgs args)
        {
            if (!searchPopup.IsOpen)
                return;
            if (args.Key == Key.Enter)
                OpenSearchResult();
            else if (args.Key == Key.Escape)
                searchPopup.IsOpen = false;
            else if (args.Key == Key.Down || args.Key == Key.Up)
            {
                int step = args.Key == Key.Down ? 1 : -1;
                searchResults.SelectedIndex = Math.Max(0, Math.Min(searchResults.Items.Count - 1, searchResults.SelectedIndex + step));
                searchResults.ScrollIntoView(searchResults.SelectedItem);
            }
            else
                return;
            args.Handled = true;
        }

        private void OpenSearchResult()
        {
            var item = searchResults.SelectedItem as ListBoxItem;
            var match = item == null ? null : item.Tag as SearchEntry;
            if (match == null)
                return;
            searchPopup.IsOpen = false;
            settingsSearch.Clear();
            var page = pages[match.Page];
            SelectPage(page);
            if (match.Target != null)
                Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(() =>
                {
                    match.Target.BringIntoView();
                    match.Target.Focus();
                }));
            else
                navigationItems[page].Focus();
        }

        private static Border Card(UIElement child, string background = "Card")
        {
            var card = new Border {
                BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Child = child
            };
            card.SetResourceReference(Border.BackgroundProperty, background);
            card.SetResourceReference(Border.BorderBrushProperty, "Line");
            return card;
        }

        private static TextBlock Glyph(string glyph, double size, string foreground)
        {
            var block = new TextBlock {
                Text = glyph, FontSize = size, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
            };
            block.SetResourceReference(TextBlock.ForegroundProperty, foreground);
            return block;
        }

        private sealed class SettingsPage
        {
            internal readonly string Title;
            internal readonly string Group;
            internal readonly string Glyph;
            internal readonly FrameworkElement Content;
            internal readonly bool IsSidebarFooter;

            internal SettingsPage(string title, string group, string glyph, FrameworkElement content, bool isSidebarFooter = false)
            {
                Title = title;
                Group = group;
                Glyph = glyph;
                Content = content;
                IsSidebarFooter = isSidebarFooter;
            }
        }

        private sealed class SearchEntry
        {
            internal readonly string Label;
            internal readonly int Page;
            internal readonly FrameworkElement Target;
            internal readonly string Hint;

            internal SearchEntry(string label, int page, FrameworkElement target, string hint)
            {
                Label = label;
                Page = page;
                Target = target;
                Hint = hint;
            }
        }
    }
}
