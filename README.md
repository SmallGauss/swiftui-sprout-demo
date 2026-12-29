# 小芽 · Sprout

用 Windows 编辑原生 SwiftUI 应用，把编译和测试交给 GitHub Actions 的 macOS 运行器。小芽每次浇水都会变化，浇三次后开花。可以撤销上次浇水，也可以在开花后重新种植。

## 一次构建会做什么

1. 在标准 `macos-26` 运行器上用 CoreSimulator 选择 iPhone，优先使用最新可用系统上的 iPhone 17 Pro。没有预建设备时，使用已安装的 iOS 运行时创建设备。
2. 构建 App 和两个测试目标，再启动选中的模拟器，运行 XCTest 与 XCUITest。两项单元测试检查上下界、撤销和重置，一项界面测试操作真实按钮并核对文案和状态。
3. 从测试附件导出初始、首次浇水和开花三张 PNG。任一阶段失败、测试通过数不足三项或截图缺失，工作流都返回失败。已生成的日志和截图仍会尝试上传。
4. Windows 助手按提交 SHA 查找运行记录，等待结果并下载到 `.runs/<运行编号>-<尝试次数>/`。相同分支的新推送会取消旧的未完成运行。

这是按提交启动的临时构建环境。Windows 上可以查看代码、错误和静态截图。交互操作由 UI 测试脚本执行，运行结束后云端虚拟机会回收。

## 第一次使用

需要 Git for Windows、PowerShell 5.1 或 7 和 GitHub CLI。当前交付的 Windows 工作目录已经带有本地 GitHub CLI，脚本依次查找 `.tools\gh\bin\gh.exe` 和 PATH 里的 `gh.exe`。从 GitHub 重新克隆时，可用 `winget install --id GitHub.cli -e` 安装后重开终端。无需在 Windows 安装 Xcode 或 Swift。

脚本保留显式设置的代理环境变量。如果 Windows 已为 GitHub 网站、API 和下载域名统一配置了同一个本机回环代理，脚本会在运行期间沿用它，退出时恢复原有环境变量。不会更改系统网络设置。

在项目根目录打开 PowerShell，先运行 `git remote -v`。按仓库状态选择一次即可。

- **已经配置了自己的公开仓库**，运行 `.\ios.ps1 doctor` 检查登录和远程地址。运行 `.\ios.ps1 fetch` 获取当前提交的推送结果。
- **只有独立的本地 Git 仓库，没有远程地址**，先检查 `git log --oneline` 和 `git ls-files`。确认提交历史可以公开后，运行下面的首次发布命令。按 GitHub 官方设备页提示完成登录。脚本会在当前账号下新建公开仓库 `swiftui-sprout-demo` 并首次推送，不会覆盖同名仓库。若已经创建成功但推送中断，继续运行 `.\ios.ps1 push`。

```powershell
.\first-run.ps1 -PublishPublicDemo
```

如果本机执行策略拦截了已检查的本地脚本，可仅为本次进程运行 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\ios.ps1 doctor`。不需要更改系统执行策略。

## 日常开发

用 VS Code 打开当前目录。界面和绘图在 [SproutApp.swift](Sprout/SproutApp.swift)，计数逻辑在 [SproutProgress.swift](Sprout/SproutProgress.swift)。Xcode 使用文件夹同步，新建的 Swift 文件放入对应目标目录即可。测试分别位于 [SproutTests](SproutTests) 和 [SproutUITests](SproutUITests)。

例如，修改 `SproutApp.swift` 的说明文字，检查差异，提交后再推送。Windows 脚本不会替你暂存或提交文件。

```powershell
git diff
git add -- Sprout/SproutApp.swift
git commit -m "Adjust the watering hint"
.\ios.ps1 push
```

推送到 `main` 和 `dev/**` 均自动构建。也可以在 GitHub 的 **Actions → Sprout iOS → Run workflow** 手动运行。若终端关闭，使用 `.\ios.ps1 fetch` 继续等待当前提交。手动运行或查阅旧记录时，使用 `.\ios.ps1 fetch -RunId 123456789`，把数字换成运行页面网址末尾的编号。

## 怎么定位失败

| 下载目录中的文件 | 用途 |
| --- | --- |
| `errors.txt` | 先看第一条错误、相对文件路径和行号。成功时给出通过提示 |
| `xcode.log`、`simulators.json`、`device.txt`、`boot.log` | 复核 Xcode、可用目标、选中的模拟器和启动过程 |
| `build.log`、`test.log` | 查看完整编译输出和测试过程。若编译失败，不会生成测试日志 |
| `tests.json`、`attachments.json`、`export.log` | 复核通过数、失败信息和截图导出记录 |
| `screenshots/01-start.png`、`02-watered.png`、`03-grown.png` | 查看模拟器上三个阶段的全屏截图 |
| `actions.log` | 若构建产物未生成或已过期，助手会尝试下载运行日志 |

修复时先改第一条有效报错对应的源码，再执行 `git diff`、`git add -- <改过的文件>`、`git commit -m "Fix build"`、`.\ios.ps1 push`。如果是文案改动引发界面断言失败，核对 [界面测试](SproutUITests/SproutUITests.swift) 后再调整预期。也可把运行编号交给开发助手，请它读取本地日志、修复并重新运行。流水线本身不会自动改写代码或无限重试。

## 费用与隐私

- [GitHub 的计费说明](https://docs.github.com/en/actions/concepts/billing-and-usage)将公开仓库的标准托管运行器列为免费。工作流只允许公开仓库，使用 [标准 macOS 运行器](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)，不使用大型运行器、定时任务或付费服务。单次任务上限 20 分钟，云端构建产物设置为保留 1 天，下载到本机的文件可继续使用。
- 公开仓库的代码、提交记录、日志和界面内容均应按公开信息处理。不要提交私钥、证书、真实用户数据或私有业务代码。`.tools/`、`.runs/` 和常见密钥文件已加入忽略清单，提交前仍需查看 `git diff --cached`。
- 仅针对 iOS 模拟器，使用 Xcode 的本地模拟器签名机制，不配置 Apple 付费开发者账号、真机安装证书、App Store 发布或开发者密钥。
- 如果仓库改为私有，工作流将跳过，Windows 助手也会拒绝推送。不要依赖私人仓库的剩余额度来保证零费用。
