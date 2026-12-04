# SmartZip

SmartZip 是 Windows 上的压缩和解压工具。它基于 7-Zip，支持右键批量解压、解压前预览、密码库、嵌套解压和解压后的文件整理。

## 开始使用

1. 解压下载的安装包，运行 `SmartZip.exe` 打开设置。主页可选择压缩包，也可以直接把压缩包拖进窗口。
2. 在「设置 → 资源管理器 → 关联」中选择要注册的项目，再应用对应的菜单设置。Windows 11 的经典右键菜单可通过「显示更多选项」打开。
3. 在「解压设置 → 常规」选择输出位置、是否创建同名文件夹和嵌套解压方式。设置修改会自动保存。

![SmartZip 主页，显示配置导入导出、快速访问和常用设置](pic/smartzip-home.png)

## 解压与预览

- **解压前预览**可查看文件数、解压后大小、加密状态和顶层项目。多选时可在压缩包之间切换，再查看包内目录或按当前规则计算的预计解压结构。目录加密时可先输入密码预览，再决定是否解压。
- **智能解压**可并行处理多个压缩包。分卷压缩包从第一卷开始处理，输出可以放在源目录、指定位置或同名文件夹中。
- **手动指定编码解压**可选择常用代码页，也可输入并保存自定义编号。对于格式兼容性问题，可启用 bsdtar、WinRAR 或 UnRAR 作为备用工具。
- **文件整理**支持排除、删除和重命名规则。解压结果可复制到指定位置，并可选择复制成功后删除最初的解压产物。

![解压前预览，显示压缩包和目录视图的下拉框及展开后的目录](pic/smartzip-preview.png)

![手动指定代码页窗口，显示常用代码页下拉框和编号输入框](pic/smartzip-codepage.png)

## 密码库与配置备份

在「解压设置 → 密码库」可新增、修改、删除或分类管理密码，也可以从文本或旧版 `SmartZip.ini` 批量导入。解压时可优先尝试常用密码，并选择是否保存成功用过的密码。

打开「密码库保护」并设置解锁密码后，SmartZip 会加密已保存的密码、分类、使用次数和最近使用的密码。请牢记解锁密码。

- **每次使用时解锁**：进入密码库页面，或新的解压任务需要尝试已保存密码时，输入解锁密码。
- **重启前保持解锁**：本次 Windows 登录期间解锁一次即可。重启或注销 Windows 后需要重新解锁。

![密码库保护窗口，显示解锁密码和确认密码输入框](pic/smartzip-password-protection.png)

主页的「导出配置」将设置、规则和完整密码库备份为 `.ini`。开启密码库保护后，这种备份会保留加密状态。「导入配置」会先备份当前配置，再应用所选配置并重新打开设置窗口。

密码库里的「导出密码」会将全部密码单独保存为可重新导入的明文 `.txt`。请妥善保管明文导出文件和开启保护前的明文备份。

## 任务与日志

在「运行与日志 → 任务列表」可查看排队中和正在处理的任务，搜索历史记录、查看处理步骤、重试失败或中断的任务，以及打开产物或复制路径。

![任务列表，显示解压任务和处理步骤](pic/smartzip-tasks.png)

## 命令行与 AI Agent

选项写在操作名称之后、文件路径之前。含空格的路径请用双引号包起来。

| 操作 | 示例 |
| --- | --- |
| 智能解压 | `SmartZip.exe x "C:\Downloads\sample.zip"` |
| 解压前预览 | `SmartZip.exe preview "C:\Downloads\sample.zip"` |
| 手动指定代码页 | `SmartZip.exe xc "C:\Downloads\sample.zip"` |
| 用 7-Zip 打开 | `SmartZip.exe o "C:\Downloads\sample.zip"` |
| 创建压缩包 | `SmartZip.exe a --format=zip "C:\Work\Files"` |
| 独立复制 | `SmartZip.exe copy "--to=D:\Backup" "C:\Work\Files"` |

解压、复制和压缩都可以用 `--result` 输出 JSON。可将其中的 `tasks[].outputs` 传给下一条命令。设置中的「运行与日志 → 命令行参考 → 复制调用指南」可生成带本机可执行文件路径的调用说明。完整参数与示例见 [SmartZip-Agent.md](packaging/SmartZip-Agent.md)。

## 打包与测试

在 Windows 上使用 `build.ps1` 打包。加 `-NoDeploy` 可在 `Releases` 目录生成本地安装包，加 `-Test` 会先运行全量回归。准备分发的安装包可通过 `-IniSource` 指定一份干净的默认配置。

```powershell
.\tools\selftest.ps1 -Package .\Releases\SmartZip_4.10.10
```

自测涵盖压缩格式、加密和分卷、嵌套解压、输出规则、并行任务、复制与压缩，以及密码库保护、配置恢复、预览窗口和代码页选择。界面用例需要可交互的 Windows 桌面。加 `-Keep` 可保留测试目录。

更多用法见 [功能说明](packaging/功能说明.md)，INI 字段见 [INI 设置](ini.md)。

## 项目来源

本仓库是在 [vvyoko/SmartZip](https://github.com/vvyoko/SmartZip) 基础上的二次开发版本，由 [HeathCHEN/SmartZip](https://github.com/HeathCHEN/SmartZip) 维护。原始版权归 vvyoko 所有，项目使用 [MIT 许可证](LICENSE)。
