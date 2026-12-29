# WatchTower 发布与回退

[第五阶段记录](phase-5-verification.md)保留 1.1.0 的验收结果。自用版和公证版共用[发布说明](release-notes.md)。

## 标签自动发布自用版

推送与项目版本一致的稳定标签后，工作流验证两种处理器架构，分别构建并校验 Xcode 与直接编译的镜像。发布步骤只下载本次同一运行中已验证的 Xcode 镜像，对照构建清单、版本、远端标签和 SHA-256 后新建 GitHub Release。标题和正文标明临时签名、未公证。系统可能拒绝打开。版本不一致、摘要不一致、已有同名发布或任一步失败都会停止，不会覆盖已有资产。

如需走下方的 Developer ID 正式流程，应在推送新标签前设置仓库变量 `REQUIRE_NOTARIZATION=true`，此时标签只触发验证。自用版本与公证版本使用不同的版本号和标签。

## 1　核对版本与测试

1. 在 [Version.xcconfig](../Version.xcconfig) 更新三段式版本与递增构建号，同步更新说明稿与升级基线。应用标识应保持 `app.watchtower.mac`。当前测试版本为 `1.1.2`，构建号 `4`，对应标签 `v1.1.2`。不要移动已经分发的标签。
2. 在已完成 Xcode 首次配置的 Mac 执行以下命令。对照目录必须尚不存在。故障排查可运行 `Scripts/test.sh`，它无法核实 Xcode 测试宿主。
3. 检查 Xcode 和直接编译两个 JSON 中的版本、构建号、应用标识、架构、最低系统和文件名。二进制和 DMG 本身因打包工具不同可能有不同的摘要。
4. 在版本与测试验证通过的提交上准备匹配标签。分支推送和拉取请求只能生成 `WatchTower-test`，没有发布写权限。临时签名包仅供自用，不能作为公证版分发。

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
set -eo pipefail
Scripts/test-release.sh
xcodebuild -project WatchTower.xcodeproj -scheme WatchTower -configuration Debug \
  -destination 'platform=macOS' -parallel-testing-enabled NO \
  -derivedDataPath build/tests CODE_SIGN_IDENTITY="-" test 2>&1 | tee tests.log
Scripts/verify-builds.sh build/compare
```

[工作流](../.github/workflows/release.yml) 在 macOS 15 的 Apple 芯片上以 Xcode 共享方案运行测试，在 Intel 虚拟机上用独立 XCTest 运行同一套测试，避免图形驱动在启动应用时崩溃。手动运行工作流时还会验证 macOS 26 的两种架构。运行器清单参见 [GitHub 官方说明](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)。自动化检查不能替代下述安装验收。

为减少 Apple 芯片运行器排队，推送到 `main` 或自用版标签时，工作流会检查最近 10 次主分支推送。只有同一提交或祖先提交在 24 小时内通过 Apple 芯片测试，且源码、资源、工程、版本、脚本和测试步骤均一致时，才会[复用测试结果](../.github/verified-arm.py)，原任务链接记在 `route` 日志里。无法确认时重新测试。Intel 任务每次都重新测试并构建两份通用镜像，不复用安装包。拉取请求和手动运行始终重新测试全部所选平台。

## 2　配置签名并生成候选

使用受保护的稳定版标签，将 `signing`、`release` 两个 GitHub 环境限制到这些标签并设置审核人。团队编号 `APPLE_TEAM_ID` 应配置为两个环境都可读取的仓库变量。仅在 `signing` 环境提供下面的机密。请勿写入仓库、工单、输出日志或聊天。

| 机密 | 内容 |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64`、`P12_PASSWORD` | 可导出的 Developer ID Application 证书及其私钥，PKCS#12 单行 Base64 与独立密码 |
| `ASC_KEY_P8_BASE64`、`ASC_KEY_ID`、`ASC_ISSUER_ID` | 具有公证权限的 App Store Connect 团队密钥，单行 Base64、密钥 ID、签发者 ID |

在 Actions 的 `Verify and package` 上选择稳定版标签，指定 `operation=candidate`。候选步骤读取经验证的 Xcode 镜像，在一次性钥匙串内选择对应团队唯一有效的 Developer ID Application 身份。脚本复制应用后重新签名，保留强化运行时并要求安全时间戳。按 [Apple 公证要求](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)和[自定义公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)依次处理应用和 DMG。

1. 验证签名、证书链、团队及各架构，用 ZIP 提交应用。要求返回 `Accepted` 和有效提交 ID，再向原应用附加票据并验证。
2. 将已附票据的应用装入 DMG，对 DMG 签名并单独提交、附票和验证。检查系统策略、只读挂载内容和内外程序摘要。
3. 从成功运行的 `WatchTower-candidate-<run_id>` 下载五个文件，包括 DMG、`.sha256`、`candidate.json` 以及应用和镜像各一份公证回执。保留运行编号、提交、回执和各平台测试日志。失败或超时均停止，不会回退到临时签名。

在本机单独诊断签名时，可在钥匙串中配置含私钥的身份和 `notarytool` 凭据配置文件。设置 `NOTARY_PROFILE` 为已有的配置文件名，`APPLE_TEAM_ID` 为对应的团队编号。`Scripts/release.py candidate` 会真实提交到 Apple，仅用于已经授权的正式操作，并要求候选运行编号、标签、检出提交和本次 Xcode 测试日志。公开流程只接受来自同一仓库、同一标签及提交的成功候选工作流。

## 3　用下载的原包验收

每个拟支持组合都应保留独立记录，至少覆盖实际打包的两种处理器，包含最低系统和常用系统。先在构建 Mac 上核对下载目录。将 `CANDIDATE` 设置为解压目录的绝对路径，`APPLE_TEAM_ID` 从仓库配置独立取得。保留校验值和下列检查结果。

```bash
version=$(python3 Scripts/distribution.py get MARKETING_VERSION)
dmg="WatchTower-$version.dmg"
(cd "$CANDIDATE" && shasum -a 256 -c "$dmg.sha256")
python3 Scripts/distribution.py dmg "$CANDIDATE/$dmg" --team "$APPLE_TEAM_ID"
```

在干净测试账号、测试 Mac 或还原后的虚拟机上，通过浏览器下载同一候选。保留下载隔离属性和系统安全策略，不要修改安装包或重新签名。逐台记录系统版本与构建号、机型、架构、DMG SHA-256、测试账号是否全新、各检查结论与异常截图。

| 场景 | 操作和通过条件 |
| --- | --- |
| 全新安装 | 无旧偏好，双击 DMG，拖入“应用程序”，推出后从 Finder 打开。系统接受签名，关于窗口版本正确，菜单栏、主窗口和五项指标可用。断网后在干净快照再试一次，以验证附票。 |
| 旧版升级 | 从此前验证可运行的 1.0.0 环境开始，记录旧版标识及偏好，改为暗色、2 秒、CPU 菜单栏。⌘Q 退出，备份旧应用，替换后重启。旧偏好保留，新增规则使用默认值，默认不请求通知。 |
| 权限与数据 | 分别测试拒绝、允许和关闭通知。静默仍记录，手动开启仅对新事件生效。设置登录启动后注销再登录，核对系统状态并恢复原设置。菜单栏切换到主窗口时指标一致。运行中回看趋势，⌘Q 后重开历史和异常均为空，自定义规则仍在。 |
| 硬件差异 | 在缺少 GPU 或部分传感器的设备上核实“不可用”、真实零值、其他页面可切换。分别确认 CPU 全机占用、内存压力和进程排行口径。 |
| 回退 | 依照第 5 节操作，确认旧版可正常打开、没有多余通知，重新升级后保存过的规则仍能读取。 |

单机开发时可用下面的命令复测文件复制与偏好兼容。脚本仅操作临时目录，先逐文件比对未改动的安装副本，再对第二份副本分配随机应用标识并临时签名。它会依次打开并退出 5 个测试窗口。仅对自己的可信构建运行，不用于正式 Gatekeeper、登录项或通知权限验收。

```bash
python3 Scripts/test-install.py build/local/dist/WatchTower-1.1.2.dmg /path/to/WatchTower-1.0.0.dmg
```

## 4　发布已验收的同一份 DMG

再次手动选择原标签，指定 `operation=publish`。填写原候选工作流的数字编号 `candidate_run_id`、实测的 64 位小写 `accepted_sha256`、以空格分隔的 `tested_platforms`（每台填写 `架构@系统版本`），全部验收通过后才勾选 `install_accepted`。在受保护的 `release` 环境核对人工记录。

发布步骤重跑测试，核对工作流来源、标签、提交、团队、版本、两份回执、签名、票据和镜像摘要。原候选过期、缺少任一架构、同名发布或草稿已存在都会停止。通过后以 [GitHub CLI](https://cli.github.com/manual/gh_release_create) 新建发布，只上传验收过的 DMG 和校验文件。保留审批 JSON 和原候选证据。严禁通过替换同名文件修正发布。若要修改程序，递增版本并从头验收。

## 5　停止分发与回退

1. 发现无法启动、偏好丢失或重复通知时，暂停后续发布。记录受影响的版本、提交、校验值、系统与复现步骤，保留故障包和验收记录。若已公开，由具有权限的发布负责人撤下问题资产，标明受影响范围并指向已验证版本。未公开时停止审批即可。
2. 关闭异常通知并按 ⌘Q 退出。保留用户偏好，恢复升级前备份的可信版本，检查签名和系统提示。重新打开后检查菜单栏、偏好、登录项和通知。若旧包被系统拒绝，停止回退并保留备份，不降低系统安全设置。
3. 公开的 [1.0.0](https://github.com/paul8602/WatchTower/releases/tag/v1.0.0) 使用临时签名。它是偏好迁移基线，无法保证能在全新设备上通过系统检查。没有可用旧版时，暂停使用并等待已重新签名、公证和验收的新版本。自用包仅供开发机排查。
