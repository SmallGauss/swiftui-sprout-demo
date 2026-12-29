# 小芽 · 在 Windows 开发原生 SwiftUI 应用

给小芽浇三次水，它会开花。撤销后可以重新浇水，点「再种一株」会保留本次打开 App 以来的开花数。数据只存在内存里。最低支持 iOS 17。

## 在 Windows 上运行

需要 Git for Windows、PowerShell 5.1 或 7、GitHub CLI。脚本优先使用本地 `.tools\gh\bin\gh.exe`，也支持 PATH 里的 `gh.exe`。重新克隆时可通过 `winget install --id GitHub.cli -e` 安装后重开终端。Windows 不需要安装 Xcode、Swift 或苹果证书。

在项目目录打开 PowerShell，首次执行 `.\first-run.ps1` 完成 GitHub 登录并检查仓库。已经登录则直接运行 `.\ios.ps1 doctor`。两个命令都不会创建或公开仓库。已有代理变量会保留，否则脚本可在进程内沿用 Windows 对 GitHub 域名统一配置的本机回环代理。

| Windows 命令 | 作用 |
| --- | --- |
| `.\ios.ps1 push` | 推送当前分支已提交的代码。仅用于下方公开演示仓库，工作区须干净 |
| `.\ios.ps1 dispatch` | 通过 GitHub CLI 重新构建远端与本地一致的 HEAD，无需新提交。已有相同提交正在运行时会提示运行编号 |
| `.\ios.ps1 fetch` | 等待当前提交的推送构建并取回结果 |
| `.\ios.ps1 fetch -RunId 123456789` | 用运行页面网址中的实际编号替换示例数字，下载指定运行的结果，包括手动触发的运行 |

这些命令会等待结果并将文件下载到 `.runs/<运行编号>-<尝试次数>/`。查看 `screenshots` 中的三张全屏图，或取用 `Sprout-unsigned.ipa`。助手会核对 SHA-256。云端只保留产物一天，本地下载不受此限制。每次运行会分配临时 macOS 主机，可能需要排队。Windows 无法直接操作云端桌面或打开 iOS 模拟器。

## 修改代码和排错

[SwiftUI 画面](Sprout/SproutApp.swift)和[计数逻辑](Sprout/SproutProgress.swift)分开维护。[单元测试](SproutTests/SproutTests.swift)覆盖计数上下界、撤销、重新浇水及重复种植。[界面测试](SproutUITests/SproutUITests.swift)用无障碍标识点击按钮，检查标题、进度、开花计数和重置结果，保存三张截图。

例如，修改浇水提示后只提交已经检查过的文件。

```powershell
git diff
git add -- Sprout/SproutApp.swift
git diff --cached
git commit -m "Adjust watering hint"
.\ios.ps1 push
```

构建失败时，先看 `errors.txt` 里第一条有效诊断和行号，再核对对应日志。修复后提交并重新推送。可让开发助手读取指定运行的日志并继续修改和复测。工作流自身只有仓库读取权限，不会自动改写代码、发布 Release 或无限重试。

| 阶段 | 下载文件 |
| --- | --- |
| 工程生成和模拟器选择 | `generate.log`、`xcode.log`、`simulators.json`、`device.txt` |
| 编译与启动 | `build.log`、`boot.log` |
| 测试和截图 | `test.log`、`tests.json`、`attachments.json`、`export.log`、`screenshots/` |
| 真机构建 | `device-build.log`、`ipa.json`、`Sprout-unsigned.ipa` 和校验文件 |
| 无可用产物时 | 助手尝试将 GitHub Actions 日志下载成 `actions.log` |

## 模板与工具

[工程配置](project.yml)、资源目录及打包方法改编自 [hoangnd107/ios-swiftui-app-template](https://github.com/hoangnd107/ios-swiftui-app-template/tree/ee99d6508ce6d3a75a12b0c3fff8ac5089edf0f2)，保留 [MIT 许可](ThirdParty/ios-swiftui-app-template/LICENSE) 和示例图标。工作流校验 [XcodeGen 2.49.1](https://github.com/yonaskolb/XcodeGen/releases/tag/2.49.1) 下载摘要，在临时目录根据 `project.yml` 生成独立工程。模拟器和真机构建使用同一份新工程。仓库原有的 `.xcodeproj` 只供旧版兼容，云端以模板为准。

在 Windows 可以选装 [OpenAI 的 SwiftUI 子技能](https://github.com/openai/plugins/tree/main/plugins/build-ios-apps)及 [AvdLee 的 SwiftUI 指南](https://github.com/AvdLee/SwiftUI-Agent-Skill)。技能是开发工具的本机配置，未放入仓库。模拟器在 GitHub 的 Mac 上由 Xcode、CoreSimulator 和 XCTest 驱动，无需在 Windows 启动 XcodeBuildMCP 或 [ios-simulator-skill](https://github.com/conorluddy/ios-simulator-skill)。

## iPhone 安装边界

[真机打包脚本](ci/package_ipa.py)单独使用 `iphoneos` 和 Release，关闭签名。它检查压缩包、Info.plist、可执行权限、arm64 Mach-O 的 iOS 平台标记以及描述文件。若本机装有 Python 3，可在项目根目录运行 `python ci/package_ipa.py "<IPA 的完整路径>"` 复查。

**未签名 IPA 不能直接点开安装。** Windows 端可以自行评估 [Sideloadly](https://sideloadly.io/) 等第三方工具，在本机用自己的 Apple 账户重新签名并安装到受信任的 iPhone。按设备提示启用开发者模式。根据 [Apple 免费个人团队限制](https://developer.apple.com/help/account/basics/about-your-developer-account)，描述文件通常 7 天到期，需要重新签装。请勿将 Apple 账户密码、验证码、私钥或设备资料发到聊天或仓库。

## 费用和隐私

仅 [SmallGauss/swiftui-sprout-demo](https://github.com/SmallGauss/swiftui-sprout-demo) 这个公开演示仓库允许脚本推送和触发云端运行。推送 `main` 或 `dev/**` 会自动构建，同一分支的新运行会取代旧运行。使用[公开仓库的免费标准运行器](https://docs.github.com/en/actions/concepts/billing-and-usage) `macos-26`，每次作业上限 27 分钟，无定时构建或付费服务。

**不要把私人代码放入这个公开仓库。** 提交、日志、截图和 IPA 均应按公开内容处理。私有项目请另建本地目录和独立私有仓库，核对 GitHub 计算与存储额度及超额停用设置后，再单独配置工作流。公开演示的权限设置不会自动套用到私人项目。
