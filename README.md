# WatchTower / 瞭望塔

macOS 系统资源监控工具。菜单栏弹出紧凑面板，也可打开完整主窗口。支持亮色、暗色与跟随系统。

## 功能

- 内存：压力、占用、App / 联动 / 已压缩 / 可用、Top 进程、分页与交换
- CPU：总占用、每核占用、负载、热压力、Top 进程
- 网络：上下行速率、累计流量、活动接口
- 磁盘：读写速率与卷容量
- GPU：利用率与显存

## 构建

需要本机已安装 Xcode。若已同意 Xcode 许可，可用：

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project WatchTower.xcodeproj -scheme WatchTower -configuration Debug -derivedDataPath build
open build/Build/Products/Debug/WatchTower.app
```

若当前环境尚未完成 `xcodebuild -license`，可用脚本直接调用 Xcode 工具链：

```bash
chmod +x Scripts/build.sh
./Scripts/build.sh
open build/WatchTower.app
```

首次运行后会打开主窗口，菜单栏也会出现瞭望塔图标。点击图标打开监控面板，也可从面板进入主窗口和设置。

## 发布

推送任意 tag 后，GitHub Actions 会自动编译 Release 包、生成 DMG，并创建对应 Release：

```bash
git tag v1.0.0
git push origin v1.0.0
```

本地也可手动打包：

```bash
./Scripts/build.sh
./Scripts/package-dmg.sh build/WatchTower.app 1.0.0
```

