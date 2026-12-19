# Pillxa 客户端 CI/CD

这条流水线交付 Windows x64 安装器和便携包，以及 Android ARM64、ARMv7、x64 三个 APK。每个附件都能追溯到测试通过的提交。工作人员日常使用稳定版。维护人员从 Actions 下载候选包做工程验证。[工作流](../.github/workflows/client.yml)

## 从提交到下载

| 入口 | 执行内容 | 下载位置 |
| --- | --- | --- |
| PR、推送 main | 并行检查 Flutter、四个 Dart 包、Windows Debug 和 Android Debug。新提交取消同一 PR 或分支的旧检查 | 对应运行的测试日志及 LCOV 报告 |
| 手动运行 | 检查所选提交，验证安装升级，生成两个平台的候选包。自动编号为 `v<应用版本>-pre.<运行号>` | 该次运行的 Artifacts |
| 原仓库推送 `vX.Y.Z-pre.N` 或 `vX.Y.Z-pre.N+M` | 验证标签和提交，运行同样的检查，构建候选包。Android 使用开发身份，仅供模拟器 | Artifacts 和 GitHub Pre-release |
| 原仓库推送 `vX.Y.Z` | 标签须指向 `origin/main` 可达的提交，版本和构建号须通过校验。全部检查通过后签名打包，重新读取文件核对正文按钮与摘要 | Artifacts 和 GitHub Releases，正式版设为 Latest |

在仓库的 **Actions → Pillxa Client** 选择运行。完整产物名为 `Pillxa-<原始标签>-<40 位提交>`，保留 14 天。解压后打开 `release.md` 即可按平台找到文件。仅在 Actions 分发的正文使用包内相对链接，访问权限取决于仓库。正式发布后的入口为[客户端仓库 Releases](https://github.com/ma-jiale/Pillxa/releases)。

同一工作流将检查、签名、构建和汇总固定到同一个 SHA。普通检查使用只读权限。只有原仓库的稳定标签能进入正式签名环境，只有发布作业取得 `contents: write`。不同标签分别完成构建，正式发布排队执行。[GitHub 工作流并发规则](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency)

## 应用身份和产物

| 平台 | 身份 | 附件名，V 为附件版本 |
| --- | --- | --- |
| Windows x64 | 程序 `pillxai_client.exe`。新 Inno 安装器的稳定 AppId 为 `Pillxa.Client.Windows.x64`，候选版追加 `.Candidate` | `Pillxa-V-windows-amd64-setup.exe`、`Pillxa-V-windows-amd64-portable.zip` |
| Android ARM64 | `arm64-v8a` | `Pillxa-V-android-arm64.apk` |
| Android ARMv7 | `armeabi-v7a` | `Pillxa-V-android-armv7.apk` |
| Android x64 | `x86_64` | `Pillxa-V-android-amd64.apk` |

Windows 沿用现有启动脚本指定的 x64 构建目录。安装器和 ZIP 使用同一份 Release 目录，包含程序、插件、SQLite、Flutter 数据、VC++ 运行库和项目许可。安装器使用当前用户权限。随包的 `Pillxa.cmd` 和开始菜单入口共用固定工作目录，稳定版为 `%LOCALAPPDATA%\Pillxa\Workspace`，候选版为 `%LOCALAPPDATA%\Pillxa-Candidate\Workspace`。原归档用户可在启动进程中设置 `PILLXA_WINDOWS_DATA` 为正在使用的 `release\数据\Windows` 的绝对路径，再运行 `Pillxa.cmd`。这样本机任务库和终端身份继续从原目录读取。[Windows 安装模板](../apps/client/windows/packaging/pillxa.iss)

正式 APK 沿用 `com.pillxai.pillxai_client` 和既有正式证书，候选包使用 `com.pillxai.pillxai_client.development`。打包脚本对每个实际 APK 运行 `aapt dump badging` 和 `apksigner verify --print-certs`，核对包名、调试标记、版本、ABI、最低 SDK 和证书。所有 ABI 共享同一个 `versionCode`。平板应用内更新继续由 R15 的部署清单和按哈希取包路径提供，GitHub 的客户端工作流止于分发文件。[Android 打包脚本](../scripts/ci/android.ps1) · [现有更新契约](02-workflows-and-rules.md)

每个构建作业先上传自己的 `part.json` 和文件。汇总产物额外包含 `manifest.json`、`Pillxa-V-SHA256SUMS` 和正文 `release.md`。清单含版本、提交、来源状态、平台、架构、文件形式、字节数和 SHA-256。APK 另含包名、实际 ABI、构建号、最低 SDK 和签名证书摘要。正式 Release 正文使用原始标签，附件名移除 `v` 并将 `+` 替换为点。清单校验、按钮校验和发布前复核共用同一附件定义。[版本、清单与正文](../scripts/ci/release.mjs) · [下载模板](../.github/release_template.md)

## GitHub 配置

| 位置 | 名称 | 配置值 |
| --- | --- | --- |
| Repository variable | `PILLXA_ANDROID_VERSION_FLOOR` | 接入此流程前已交付的最高正式 `versionCode`，包括此前 APK 实际使用的 ABI 偏移。确实从未分发正式 APK 时填 `0`。稳定标签必须高于此值 |
| `client-signing` environment variable | `PILLXAI_SIGNING_CERT_SHA256` | 从可信的已安装正式版本或可信签名证书取 SHA-256，支持带冒号的十六进制值 |
| `client-signing` environment secrets | `PILLXAI_SIGNING_STORE_BASE64`、`PILLXAI_SIGNING_STORE_PASSWORD`、`PILLXAI_SIGNING_KEY_ALIAS`、`PILLXAI_SIGNING_KEY_PASSWORD` | 已有生产 keystore 的 Base64、库密码、密钥别名、密钥密码 |
| `client-release` environment | `GITHUB_TOKEN` | 发布作业使用 GitHub 自动发放的令牌。仓库或组织策略须允许该作业写 Releases |

在 GitHub 为 `client-signing` 和 `client-release` 设置受保护的版本标签规则，将创建和更新正式标签的权限分配给维护者。正式密钥只进入稳定版 Android 打包步骤，在 runner 临时目录解码为 `PILLXAI_SIGNING_STORE`，任务结束即清理。`client-candidate` 使用开发签名。

当前 checkout 没有原有工作流、安装器模板或可用的公开客户端文件名。仓库 README 将客户端列为待发布。匿名读取远端 Release 列表返回 404，远端分支保护和已有附件名称尚待仓库管理员核实。需要设置必需检查时，可选择 `Client source and version`、`Flutter tests and coverage`、`Dart packages`、`Windows debug and SQLite` 和 `Android debug and JVM`。此前的归档启动约定见[原客户端说明](../apps/client/README.md)。

## 准备一版

1. 在 `apps/client/pubspec.yaml` 写 `X.Y.Z+构建号`，在 `CHANGELOG.md` 最上方的稳定版条目使用相同标题。记录本版对工作人员可见的变化以及适用的设备、接口范围。候选版取“待发布”段落。
2. 稳定版名称和构建号均递增。检查同时读取已纳入本流程的祖先标签，正式发布前还会核对已发布客户端清单。构建号由仓库记录，同一小时可以发布多个不同构建号。
3. 从仓库根目录运行下面的预览命令。示例稳定版本取当前 `pubspec.yaml` 的 `0.1.0+1`。

```powershell
node scripts/ci/release.mjs prepare v0.1.0
node scripts/ci/release.mjs prepare v1.2.3-pre.2+1
node scripts/ci/release.mjs preview-body v1.2.3-pre.2+1
```

预览会列出目标提交、应用版本、构建号、变更和完整文件名。正式定义提交并合入 `main` 后，`prepare <标签> --create-tag` 创建本地注解标签，显式使用 `prepare <标签> --push` 才推送到 `origin`。发布流程先建立草稿，逐个上传并核对 GitHub 返回的文件大小和 SHA-256，再公开。失败后重跑发布作业会补齐同一份草稿的缺失附件。已发布且内容一致时直接成功，碰到不同内容时保留原版本并报告具体文件。[发布逻辑](../scripts/ci/publish.mjs)

## 本地复现

使用 Node.js 22 或更高版本、PowerShell 7.3 或更高版本，以及客户端固定的 Flutter 3.50.1 / Dart 3.14.0。若 SDK 装在自定义目录，在本次终端设置 `PILLXAI_FLUTTER_SDK`。本地脚本优先使用该 SDK 或项目内 `.tools/flutter`，并将 Pub、Gradle 和临时文件放入项目 `.tools`。

```powershell
node --test scripts/ci/tests/*.test.mjs
pwsh -File scripts/ci/check.ps1 app
pwsh -File scripts/ci/check.ps1 packages
pwsh -File scripts/ci/check.ps1 android
pwsh -File scripts/ci/check.ps1 windows
pwsh -File scripts/ci/android.ps1 -Tag v1.2.3-pre.2+1
pwsh -File scripts/ci/windows.ps1 -Tag v1.2.3-pre.2+1
node scripts/ci/release.mjs merge v1.2.3-pre.2+1 build/client-ci/v1.2.3-pre.2+1/parts build/client-ci/v1.2.3-pre.2+1/bundle
node scripts/ci/release.mjs verify v1.2.3-pre.2+1 build/client-ci/v1.2.3-pre.2+1/bundle
```

Android 使用项目 Gradle Wrapper 9.3.1、AGP 9.1.1、CI JDK 17、Android SDK 36、Build Tools 36.0.0、NDK 28.2.13676358 和 CMake 3.22.1。可用 `ANDROID_HOME` 和 `JAVA_HOME` 指定现有安装。Windows 需要 x64 Visual Studio C++ 桌面工具链、插件符号链接支持和 Inno Setup 6。可用 `PILLXA_ISCC` 指定 `ISCC.exe`。两端分别构建后将 `parts/android` 和 `parts/windows` 复制到同一父目录再汇总，使用空的目标目录。开发工作区生成的清单标成 `working-tree`，CI 要求是 `commit`。[Android 工具链兼容表](https://developer.android.com/build/releases/agp-9-1-0-release-notes) · [Gradle 分发包校验值](https://gradle.org/release-checksums/)

在专用 x86_64 Android 模拟器上先运行 `check.ps1 android`，再运行 `pwsh -File scripts/ci/android-upgrade.ps1`。脚本只接受未安装此开发包的模拟器。它安装、启动、写入应用私有文件，以更高构建号覆盖安装，再核对文件和进程。Windows 托管 runner 从 ZIP 启动程序，先安装标记为 `0.0.0` 的夹具，再用当前安装器升级，检查 AppId、版本、程序文件和工作目录标记，并启动安装后的程序。[Android 升级演练](../scripts/ci/android-upgrade.ps1) · [Windows 安装演练](../scripts/ci/windows-smoke.ps1)

## 本轮验证

2026-12-01 至 12-02，在 Windows x64 工作区执行。Android 本机编译使用既有 Android Studio JBR 25。发布测试使用临时 Git 仓库、样本文件和 GitHub CLI 替身，所有标签演练均在本地完成。

另用只含当前客户端源码和发布工具的干净 Git 检出，实际打出 `v0.1.0-pre.4+1` 的三个 APK。本地验证快照为 `deba79be5ad8648206f4b54896fc1c89f8064b09`，该 SHA 仅存在于临时仓库。SQLite x64 原生依赖下载超时后，使用依赖包公布的完整 SHA-256 核对并复用本机缓存。重新验签、内嵌项目及字体许可、三份附件的字节数和摘要均通过检查。本机结果位于 `build/client-ci/v0.1.0-pre.4+1/parts/android/`。

| 能力 | 状态 | 实际结果 |
| --- | --- | --- |
| Flutter 与四个本地 Dart 包 | 已验证 | 3 项 Flutter 测试通过。协议、执行快照、SQLite 日志各 1 项测试通过，生成式 API 客户端的更新模型往返检查通过。Windows 原生宿主两次启动读取相同终端身份 |
| 静态分析与覆盖率 | 已验证 | 69 条既有分析诊断按规则、文件、源码和信息匹配，新诊断失败。客户端测得 1,124 / 7,262 行，15.48%，总门槛 15%。入口及 data、models、screens、theme、widgets 各有独立门槛。生成式 SDK 单独分析。每次运行可下载原始 LCOV |
| Android 构建与安装 | 已验证 | 通用 Debug APK 和三个独立 ABI 候选 APK 构建成功。三者均为开发包名、构建号 1、最低 SDK 24，证书一致。Android 35 x86_64 模拟器上构建号 1 → 2 的覆盖安装、私有文件保留和再次启动通过 |
| Android JVM | 已验证命令，当前无用例 | Gradle `:app:testDebugUnitTest` 成功，结果为 `NO-SOURCE`。当前 Android 工程只有 `:app` 业务模块 |
| 标签、摘要、正文与发布重跑 | 已验证 | 13 项工具测试通过，涵盖稳定版、带 `+` 的候选标签、非法标签、非 main 提交、fork、手动运行、构建号复用、缺签名、缺件、重名、调包、按钮错链、中途上传失败与重跑。GitHub 替身只在 7 个附件全部核对后设置 Latest |
| GitHub 托管运行 | 已实现待环境验证 | 工作流尚未推送。PowerShell 语法通过。actionlint 1.7.12 除尚未识别的官方 `concurrency.queue: max` 字段外通过检查 |
| Windows 二进制、安装与升级 | 已实现待环境验证 | 本机 Windows Debug 构建在 Flutter 插件符号链接权限检查处停止，未生成本轮 Windows 安装器或 ZIP。完整构建和实际安装升级等待 `windows-2022` runner |
| Android 正式签名与实体平板升级 | 已实现待环境验证 | 需要现场已有正式证书、keystore、最高已交付构建号及空闲平板。实体升级还需核对账号、设备绑定和待同步记录 |
| Windows ARM64、Homebrew、F-Droid、公告与官网下载站 | 本次不适用 | 当前 Windows 入口指定 x64。当前客户端工程未声明这些额外分发渠道 |
