# WattsUp 安装与排障指南

[English README](README.md) · [简体中文说明](README_ZH.md)

WattsUp 支持 **Apple Silicon（M 系列芯片）** 且运行 **macOS 14 及以上** 的 Mac。后台采集器需要一次管理员授权，菜单栏应用以当前普通用户权限运行。

## 从 DMG 安装或升级

1. 打开下载的 `.dmg` 安装包，将 **WattsUp.app** 拖入 **Applications（应用程序）**。
2. 首次启动若遇到 macOS 门禁拦截（安装包未经过 Apple 公证），右键点击 **WattsUp.app** 选择 **打开**（较新版本 macOS 可在 **系统设置 → 隐私与安全性** 底部点击 **仍要打开**），或在终端执行：
   ```bash
   xattr -dr com.apple.quarantine /Applications/WattsUp.app
   ```
3. 启动 WattsUp，点击菜单栏中的功率读数打开面板。
4. 点击右上角齿轮进入 **设置**，在 **守护采集器** 中选择 **安装**（升级时显示 **更新**），按系统提示输入管理员密码。
5. 等待数秒，底栏亮起绿灯并显示 **正在采集** 后，实时读数和历史图表会自动更新。

## 从源码构建或命令行安装采集器

```bash
./build.sh
./scripts/package.sh
```

若希望直接从源码目录通过终端安装守护采集器，可运行：

```bash
./scripts/setup-daemon.sh
```

脚本会编译 `wattsup-daemon` 并请求管理员授权，安装为开机自启的 `launchd` 系统服务。

## 数据目录与日志管理

- **原始采样、配置与日志：** `/Library/Application Support/WattsUp`
- **用户聚合缓存：** `~/Library/Caches/com.wattsup.app`
- 在设置中修改 **保留天数** 后，采集器会按文件名日期自动清理过期采样；守护日志超过 **2 MiB** 时会自动截断，也可在设置中手动截断。

## 常见问题排查

- **底栏持续显示「等待新采样」：**
  确认守护采集器已加载，并查看服务状态与错误日志：
  ```bash
  launchctl print system/com.wattsup.daemon
  tail -n 30 '/Library/Application Support/WattsUp/daemon.err.log'
  ```
- **升级后首次切换到 30 天 / 全部视图较慢：**
  首次打开长时间范围会建立本地聚合缓存，完成后后续切换将直接读取快照。如怀疑统计异常，可在 **设置 → 数据与缓存** 点击 **重建缓存**。
- **从源码直接运行裸可执行文件时无法在界面内安装采集器：**
  界面内的管理员安装/启停操作依赖 `.app` 包内置的脚本与守护二进制，请使用打包后的 **WattsUp.app**，或改用 `./scripts/setup-daemon.sh`。

## 卸载与彻底清理

1. 在 WattsUp **设置 → 守护采集器** 中点击 **卸载**（或执行 `sudo ./scripts/manage-daemon.sh uninstall`）。该操作会停止并移除系统服务与 `/usr/local/bin/wattsup-daemon`，默认保留历史采样。
2. 将 `/Applications/WattsUp.app` 移入废纸篓。
3. 如需彻底删除所有采样数据与本地缓存：
   ```bash
   sudo rm -rf "/Library/Application Support/WattsUp"
   rm -rf "$HOME/Library/Caches/com.wattsup.app"
   ```
