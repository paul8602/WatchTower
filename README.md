# WatchTower / 瞭望塔

macOS 系统资源监控工具。菜单栏弹出紧凑面板，也可打开完整主窗口。支持亮色、暗色与跟随系统。

## 功能

- 内存：压力、占用、App / 联动 / 已压缩 / 可用、Top 进程、分页与交换
- CPU：总占用、每核占用、负载、热压力、Top 进程
- 网络：上下行速率、累计流量、活动接口
- 磁盘：读写速率与卷容量
- GPU：利用率与显存

## 构建

部署目标为 macOS 14.0，Release 同时构建 Apple 芯片和 Intel 两个架构。实际验证组合见[第五阶段验收记录](docs/phase-5-verification.md)。本机需要 Xcode 和 Python 3。完成 Xcode 首次配置后可运行以下命令。

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project WatchTower.xcodeproj -scheme WatchTower -configuration Debug -derivedDataPath build
open build/Build/Products/Debug/WatchTower.app
```

自用版本也可以直接调用 Swift 工具链构建。

```bash
chmod +x Scripts/build.sh
./Scripts/build.sh
open build/WatchTower.app
```

首次运行后会打开主窗口，菜单栏也会出现瞭望塔图标。点击图标打开监控面板，也可从面板进入主窗口和设置。

## 查看全部进程

在主窗口或菜单栏的 **内存**、**CPU** 页面，点击“进程”卡片右上角的 **查看全部进程**。概览按应用汇总，主窗口展示前 10 项，菜单栏展示前 5 项。新窗口按 PID 逐行列出系统枚举的进程，同名进程和子进程也分别显示。

- 从内存页打开时默认按驻留内存降序排列，从 CPU 页打开时按 CPU 降序排列。点击列头切换排序，搜索框支持进程名、应用名和 PID。
- CPU 占用需要连续两次有效采样。采集中或系统限制读取的字段显示“—”。完整列表只在窗口可见时按需采集，不写入趋势或异常记录。

## 回看最近 1 小时

1. 在菜单栏面板底部选择指标，点击右上角的窗口按钮。最近用过的主窗口会切到同一指标并回到图表顶部。没有主窗口时会新建一个，其他窗口保留各自的页面。
2. 主窗口默认显示本次运行最近 1 小时的趋势，也可以切换到 5 或 15 分钟。CPU、内存和 GPU 显示百分比，网络显示上下行速率之和，磁盘显示读写速率之和。
3. 移动指针预览，点击或拖动锁定时刻。最近 15 分钟显示原始读数，更早的部分显示按有效时长加权的分钟均值及峰值。休眠和缺样处断线，选中时显示“无数据”。图表下方的监控详情和应用排行始终为实时数据。
4. 点击“返回实时”或按 Esc 解除锁定。选中的时刻离开 1 小时范围后也会自动返回实时。

关掉所有主窗口后，菜单栏仍会继续采样。**按 ⌘Q 退出应用会清空全部历史**，下次启动从新样本开始。历史仅保存在内存中。常规趋势只含系统指标，异常发生时才为事件保存同期应用排行。主题、刷新间隔和菜单栏显示偏好会保留。登录启动开关跟随系统状态，操作失败时设置页会显示原因和系统设置入口。

## 排查 CPU 和内存异常

在 **设置 → 异常监控** 修改规则，点击“保存规则”后生效。恢复默认规则后也需要保存。规则与通知偏好会跨启动保留。

| 指标 | 默认记录条件 | 开启通知后的提醒条件 |
| --- | --- | --- |
| CPU | 全机占用达到 90% 并持续 10 秒 | 从本次首次达标起持续 60 秒 |
| 内存 | 系统压力达到警告或严重 | 首次达到所选压力等级时 |

- CPU 阈值可设为 1% 至 100% 的整数。记录和提醒时长均可设为 1 至 3600 秒，提醒时间不得早于记录时间。缺样、休眠会中断连续计时。低于阈值并持续至少 2 秒才确认恢复。
- 内存可选“警告及以上”或“仅严重”。压力等级未知时不会触发或确认恢复。占用百分比只用于趋势图。同一事件由警告升至严重时会更新最高等级。
- **默认静默记录。** 手动开启“异常通知”才申请 macOS 权限。每个新事件最多提醒一次。拒绝授权或关闭通知不影响回看。开启通知不会补发已有事件，系统提醒不包含应用名称。
- 在菜单栏选择 CPU 或内存，点击异常条数或窗口图标。主窗口可点选趋势图上方的橙色标记或下方的时间按钮，查看时段、触发规则、峰值和同期排行。发生异常时保留一份最多 5 项的应用名与占用快照，随最近 1 小时的历史一起过期，退出即清空。
- 内存排行取进程驻留内存，CPU 排行按单核计。后台 CPU 需要两次连续有效计数。短峰结束或应用过早退出时可能没有同期排行，详情会明确标出。榜单能说明当时有哪些应用占用较高，不能单独证明卡顿原因。

## 读数说明

- 菜单栏、面板和各主窗口共用一个采样器。所有监控窗口都隐藏、最小化或被完全遮挡后，五类系统趋势仍会更新，常规采样会跳过进程扫描与卷容量查询。发生异常时按需扫描，CPU 和内存同时触发会共用一次扫描。
- 有可见窗口时按设置中的 1 秒或 2 秒刷新。后台以 2 秒或 4 秒为基础间隔，允许系统合并唤醒，分别预留 0.3 秒或 0.5 秒。重新显示页面会立即请求新数据。
- CPU 或内存页可见时共享一次进程扫描，仅加载面板前 5 名和主窗口前 10 名需要的图标。排行暂停后重新打开，CPU 需要两次有效采样。磁盘页打开、设备挂载或卸载时刷新卷列表，持续可见时约每 15 秒刷新一次容量。磁盘吞吐仍逐轮采集。
- CPU 总占用按全机计算。应用排行按各进程的 CPU 时间增量聚合，100% 代表占满一个逻辑核心，多线程应用可能超过 100%。无法读取占用的进程只在完整列表中展示，不参与应用排行。
- 冷启动和唤醒后，CPU、网络、磁盘及分页速率需要两次有效读数。采集中和不可用期间不会往历史图补零。切换网络或拔出磁盘时，只汇总仍有连续计数的接口或设备。
- 内存压力显示系统等级，无法获取时显示未知。CPU 页保留系统热压力。没有可靠温度来源时不展示温度，GPU 字段缺失时不填入零。

## 回归测试

共享方案包含独立的 `WatchTowerTests` 目标。测试源文件位于仓库根目录下的同名文件夹，不会被本地应用脚本打包。

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project WatchTower.xcodeproj -scheme WatchTower -configuration Debug \
  -destination 'platform=macOS' -parallel-testing-enabled NO -derivedDataPath build test
./Scripts/test-release.sh
```

也可以运行 `./Scripts/test.sh`。脚本从共享方案中查找已启用的测试目标，读取工程指定的测试源码目录，再直接编译模块并用 XCTest 执行。这条路径不会启动应用，无法验证 Xcode 的宿主加载和签名配置。

详见[第一阶段验收记录](docs/phase-1-verification.md)、[第二阶段性能对照与验收记录](docs/phase-2-verification.md)、[第三阶段历史回看与窗口联动验收记录](docs/phase-3-verification.md)和[第四阶段异常排查与整机验收记录](docs/phase-4-verification.md)。

## 性能对照

`Scripts/benchmark.sh` 在单独的进程中采集真实系统指标，用数值格式化和离屏渲染模拟仅图标、CPU 数值、内存面板和面板与主窗口同时显示四种负载。输出为 CSV，包含采样次数、CPU 秒数、平均与结束常驻内存、中断唤醒计数、前两次快照的延迟、进程扫描和磁盘卷查询次数。离屏测试不包含窗口合成及真实交互开销。

```bash
RUNS=3 SECONDS_PER_RUN=20 ./Scripts/benchmark.sh > /tmp/watchtower.csv
```

单独测量旧版时，将其源码根目录作为第一个参数。正式对照时，准备好原版、第一阶段完整扫描版的源码目录。每个目录均需直接包含 `WatchTower/`，优化版取自当前仓库。以下命令每轮并行运行 12 个独立测量进程，按轮次轮换启动顺序，约需 30 分钟。保持机器、电源模式和其他工作负载一致。

```bash
RUNS=3 SECONDS_PER_RUN=600 ./Scripts/benchmark.sh --compare \
  build/phase2/original build/phase2/phase1 > /tmp/watchtower-compare.csv
python3 Scripts/check-benchmark.py /tmp/watchtower-compare.csv
```

脚本只在临时副本中插入扫描计数。验收脚本读取三轮中位数，对比待测版本与第一阶段，检查常规后台扫描是否归零、CPU 时间是否下降、唤醒次数是否增加。可读取第二阶段和第四阶段的结果。首次测试使用的源码目录保存在本机的 `build/phase2/`，清理构建目录前请另存需要复测的源码。

## 测试构建与发布

[Version.xcconfig](Version.xcconfig) 统一维护应用版本、构建号、最低系统、架构和 Bundle ID。Xcode 与 Swift 脚本共用同一份 Info.plist 模板。下面的命令只生成临时签名的自用包，重复打包请换一个空目录。不要向用户分发自用包。

```bash
WATCHTOWER_BUILD_DIR="$PWD/build/local" ./Scripts/build.sh
WATCHTOWER_DIST_DIR="$PWD/build/local/dist" ./Scripts/package-dmg.sh build/local/WatchTower.app
./Scripts/test-release.sh
```

`Scripts/verify-builds.sh` 使用 Xcode 和 Swift 分别打包，校验实际架构、最低系统、版本、签名完整性与镜像内文件。测试构建和正式候选使用不同的产物目录。

推送分支、拉取请求和非稳定标签只触发测试构建。推送与版本文件一致的稳定标签（如 `v1.1.1`）会在双架构测试及打包验证通过后自动创建 GitHub Release，附上 DMG 和 SHA-256 文件。**自动发布的是临时签名、未经 Apple 公证的自用版**，macOS 可能阻止打开。

需要公证版时，在推送该版本的标签前将仓库变量 `REQUIRE_NOTARIZATION` 设为 `true`，关闭自动发布。正式分发需在 `Verify and package` 中手动选择匹配版本的标签。先用 `candidate` 完成 Developer ID 签名与公证。下载候选包，按架构完成全新安装、升级、权限和回退验收。最后用 `publish` 复验并发布同一 SHA-256 的文件。签名或公证失败会停止，不会改发临时签名包。

[发布与回退操作手册](docs/release.md) · [发布说明稿](docs/release-notes.md) · [第五阶段实测与待验收项目](docs/phase-5-verification.md)
