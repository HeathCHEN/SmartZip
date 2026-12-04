## 二开说明

- **原始项目**：[vvyoko/SmartZip](https://github.com/vvyoko/SmartZip)
- **当前维护仓库**：[HeathCHEN/SmartZip](https://github.com/HeathCHEN/SmartZip)
- **许可证**：MIT，原始版权归 vvyoko 所有，详见 [LICENSE](LICENSE)

本仓库是在原项目基础上的二次开发版本，保留原项目的智能解压、压缩、右键菜单等能力。

### 本二开版本新增/增强

- 右键多选一次传入全部文件，默认全部同时解压，不再固定数量排队 **3.5.26+**
- 分卷压缩包识别，只处理第一卷 **3.5+**
- bsdtar / WinRAR / UnRAR 三重兜底，支持 MP4+ZIP、损坏 ZIP、RAR **3.5+**
- 密码库乱码修复、去重、动态排序、批量导入、试密码进度窗口 **3.5.71+**
- 解压后复制到文件夹、复制进度/取消、结果看起来仍是压缩包时确认、复制后删除产物 **3.5+**
- 复制中途取消会清理目标端已复制的内容；大文件复制期间源文件可删除/改名 **4.9+**
- 解压结果通知：原始文件、最终产物、复制去向、失败/跳过原因 **3.5.78+**
- 日志页：列表/搜索/明细/实时刷新；日志步骤不记录时间 **3.5+**
- GitHub Actions 自动打包发布、程序内自动检查/下载/安装更新 **3.5.88+**
- 修复右键注册、多选传参、WinRAR 路径、结果通知等历史问题

完整功能用法、示例和实际效果见 [packaging/功能说明.md](packaging/功能说明.md)；打包时会复制为发布目录下的 `功能说明.md`。

## 功能介绍
 - 智能解压
    - 单文件时解压至当前文件夹
    - 多文件时解压到当前文件夹下的某个文件夹
    - 多文件可同时解压,默认全部同时(不排队),每个文件一个独立进程 **3.5+**
      - 每个文件独立解压、独立日志、独立结果通知,互不阻塞
      - 可能同时出现多个 7-Zip 进度窗口和多个结果通知
      - 右键多选会一次传入全部选中文件,每个文件独立运行 **3.5.26+**
      - 某个文件解压完就先复制它自己的结果，不等其他文件
      - 解压过程中按 `Esc` 可取消
    - 解压失败或无法识别时弹窗说明具体原因
      - 例如分卷压缩包不完整(缺少 .z02/.z03 等分卷)、不是压缩包、密码错误等
      - 被跳过的非第一卷分卷也会给出提示
    - 7-Zip 无法打开时可尝试 WinRAR 再解一次(需安装 WinRAR) **3.5+**
      - 按 renameExt 的目标后缀,并额外尝试 .zip/.rar
      - 源后缀本身就是 .zip/.rar 且文件头是压缩包,或尾部有有效 ZIP EOCD 时也会尝试
      - MP4+ZIP 复合文件会先由 WinRAR 取出内嵌 ZIP,再嵌套解压
      - WinRAR 路径留空时自动检测
    - 解压结果文件名明显乱码时,可自动调用日文乱码处理软件 **3.5+**
      - 软件已内置,路径可配置
      - 触发时本次自动复制会跳过
    - 可选把解压结果复制到指定文件夹(源文件保留) **3.5+**
      - 只有结果全是压缩包，或只有一个结果且是压缩包时才弹框确认；普通文件里夹带少量 zip 不再拦截
      - 可勾选“复制完成后删除解压产物”，只删本次解压结果，源压缩包保留
    - 密码库启动时自动修复乱码/去重,修复前备份为 SmartZip.ini.passwordbak_* **3.5.71+**
    - 启动时可自动检查 GitHub Releases 更新，下载后自动安装并重启 **3.5.88+**
    - 解压结束或失败后可弹框显示最终结果和处理过程 **3.5+**
      - 在「解压设置 → 常规」用「显示解压结果通知」开关控制
    - 压缩包包含密码时,遍历设置的密码,密码正确解压,不正确提示手动输入密码并解压
      - 自带两个密码,上次使用的密码,剪贴板复制的内容(移除了首尾空格和换行)
      - 如不想添加可以直接复制密码然后运行智能解压
      - 自动新增使用过的密码 **2.20+**
      - 动态排序密码 **2.20+**
    - 解压完成后按照指定规则处理压缩后的文件,如重命名,删除
      - 目标后缀是压缩包时,只有文件头是压缩包,或尾部有有效 ZIP EOCD 才改名; 普通 MP4/图片/文本不会被误改
    - 解压嵌套压缩包
      - 文件后缀名符合`ini-ext,extExp` 规则则解压
      - **嵌套压缩包解压后会删除**
 - 智能打开
   - 如果是压缩包则打开,如果不是则显示添加到压缩包界面
 - 压缩
   - 全是文件夹则每个文件夹生成一个压缩包, 否则生成单个压缩包

## 设置方式
 - 直接运行 `SmartZip.exe` 会显示设置界面 **3.0+**
 - 设置修改会自动保存。左下角的「新增内容」可查看更新说明和历史版本。
 - 在设置界面可调整“同时解压数量”和“解压后复制到文件夹” **3.5+**
 - **建议清空所有 `password` `rename` `delete` 然后按照需求添加**
 - 可批量从`tx`t或旧版本`ini`设置中导入密码  **3.0+**
 - 更多自定义请直接编辑ini,参考以下链接设置,后续可能不再更新ini文档
     - [INI设置](ini.md)

## 运行方式
 - 如果启用了右键,可在资源管理器中右键文件使用
    - 右键实现方式不完美
       - 由于右键菜单单次只能传递一个文件,传递多文件过于复杂
       - 目前方法为在当前窗口发送 复制(Ctrl+C) 快捷键,可能会扰乱剪贴板
       -  右键菜单有15个文件限制,解除限制访问下方链接按说明操作
          - [context-menus-shortened-select-over-15-files](https://docs.microsoft.com/zh-cn/troubleshoot/windows-client/shell-experience/context-menus-shortened-select-over-15-files)
 - 右键发送到菜单 **2.14+**
    - 不影响剪贴板
    - 不受15个文件限制影响
    - 如使用资源管理器可用此代替
    - 缺点是在二级目录里
 - 通过直接传递参数运行(推荐但比较繁杂)
   - 智能解压: `SmartZip.exe  x  file1 file2 file3 ....`
   - 手动指定编码解压: `SmartZip.exe  xc  file1 file2 file3 ....`
   - 使用7-zip打开: `SmartZip.exe  o  file1`
   - 压缩: `SmartZip.exe  a  file1 file2 file3 ....`
 - Directory Opus 示例
   - 智能解压: `SmartZip.exe x {allfilepath}`
   - 手动指定编码解压: `SmartZip.exe xc {allfilepath}`
   - 使用7-zip打开: `SmartZip.exe o {allfilepath} `
   - 压缩: `SmartZip.exe a {allfilepath} `
 - 向 `Contextmenu.exe` 传递参数或直接运行
    - 它会在运行时执行复制,然后将其传给主脚本执行
    - 选中文件然后以快捷键或其他方法调用`Contextmenu.exe`
    - 无参时默认智能解压
   - 智能解压: `Contextmenu.exe  x`
   - 手动指定编码解压: `Contextmenu.exe  xc`
   - 使用7-zip打开: `Contextmenu.exe  o`
   - 压缩: `Contextmenu.exe  a`
 - 直接运行 `SmartZip.exe` 然后拖拽文件到界面上会触发智能解压 **3.0+**
 - 拖拽文件到 `SmartZip.exe` 上会触发智能解压

## 打包与自测
  - 设置窗口使用 Windows 自带的 .NET Framework WPF。页面在 `ui/SettingsWindow.cs`，标题栏和分组导航在 `ui/SettingsNavigation.cs`，控件模板在 `ui/SettingsControls.xaml`。
  - 本地预览用 `.\build.ps1 -NoDeploy` 打包，然后运行包内的 `SmartZip.exe`。打包会把 `SmartZip.Settings.exe` 放在同一目录。
  - `.uild.ps1` 默认只编译 → 打包 → 部署，不跑自测
  - 需要全量回归（发版前）时加 `-Test`：`.uild.ps1 -Test`，会跑 `toolsselftest.ps1` 的 86 个用例（约 5-6 分钟），不通过就中止，且不会先删掉上一版发布目录
  - 单独跑自测：`.	oolsselftest.ps1 -Package <包目录>`（`-Keep` 保留临时目录；失败时退出码 1）
  - 发版 workflow（tag）会自动带 `-Test`；`.github/workflows/selftest.yml` 仅手动触发，不会每次 push 都跑
  - 自测会自动关闭测试临时目录里打开的资源管理器窗口，避免开一堆文件夹
  - 自测覆盖：zip/7z/tar/gz/bz2/xz/cab、密码库与 AES/RAR 加密、多层嵌套、改名/排除规则、分卷、损坏包、bsdtar 兜底、复制到文件夹、并行、压缩、用 7-Zip 打开
  - 压缩来源覆盖：7-Zip（多种算法）、Windows 自带 Compress-Archive、bsdtar/libarchive、makecab、WinRAR（检测到才跑）、Python 构造的特殊 zip（GBK 名、路径穿越、重复条目、数据描述符）

## 发布与更新
  - 小改动：只把 `MainVersion` 末位 +1（4.9.1、4.9.2…），提交 main，不打 tag、不发 Release
  - 发版：把 `MainVersion` 升到新的大版本（如 4.10.0），提交并打同名 tag（`v4.10.0`）推送
  - GitHub Actions 自动在 Windows runner 上编译、跑自测、打包并创建 Release
  - 每次 Release 都必须有 tag，tag 必须与 `MainVersion` 一致
  - Release 资产名形如 `SmartZip_4.8.zip`；Release 已存在则跳过，不会重复发版
  - 应用启动时默认检查 GitHub Releases（关于页可关闭或手动检查）
  - 发现新版本并确认后，下载 zip、自动替换程序文件并重启；`SmartZip.ini` 会保留

## 提示
 - **更新版本建议备份 ini以防出错**

## 预览图
 - 设置界面

![set](pic/set.gif)

 - 手动指定编码解压界面

![xc](pic/xc.jpg)

 - 右键菜单界面

![menu](pic/menu.jpg)

 - 批量解压界面

![addZip](pic/addZip.jpg)

 - 批量压缩界面

![unZip](pic/unZip.jpg)
