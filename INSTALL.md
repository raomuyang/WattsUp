# WattsUp 安装与排障

WattsUp 支持 macOS 14 及以上的 Apple Silicon Mac。采集器需要管理员授权，界面由当前用户运行。

## 从 DMG 安装或升级

1. 打开 `WattsUp-2.0.0.dmg`，将 WattsUp 拖入 Applications。
2. 启动 WattsUp，点击菜单栏中的功率读数。
3. 点击右上角齿轮，在「守护采集器」中选择「安装」或「更新」，按系统提示授权。
4. 底栏显示「正在采集」后，实时读数和图表会陆续更新。原有逐日采样兼容 v2。

以下命令从源码构建并打包。

```bash
./build.sh
./scripts/package.sh
```

若使用 PR 自动构建产物中的未签名测试包（如 `WattsUp-pr-<num>-unsigned.dmg`，仅做本地 ad-hoc 签名、未经 Apple 公证），首次打开如遇 macOS 门禁拦截，可右键点击 **WattsUp.app** 选择「打开」，或在终端执行：

```bash
xattr -dr com.apple.quarantine /Applications/WattsUp.app
```

如果通过终端安装系统采集器，运行 `./scripts/setup-daemon.sh`。脚本会先编译，再请求管理员授权。安装后采集器通过 launchd 在开机时启动。

## 设置

- 「数据与缓存」按原始采样、守护日志、聚合缓存和元数据列出用量，可重建当前用户的缓存。
- 「计量与显示」可设本地电价、货币、平台基础功耗、菜单栏样式和界面语言。
- 「守护采集器」可启停、更新或卸载服务，持久保存保留天数和峰值阈值，并经授权截断日志。
- 「SoC 芯片遥测」依据可用硬件功耗域，「整机插座估算」加入平台基线和电源效率。两种口径都只对有效采样覆盖的时段积分。

原始采样和系统日志位于 `/Library/Application Support/WattsUp`。更改保留天数后，采集器将按文件日期清理过期采样。

## 排障

- 底栏持续显示「等待新采样」时，确认采集器已加载，并查看系统服务与错误日志。

  ```bash
  launchctl print system/com.wattsup.daemon
  tail -n 30 '/Library/Application Support/WattsUp/daemon.err.log'
  ```

- 更新后首次显示长时间范围需要生成聚合缓存。完成后各范围从已计算的快照读取。
- 从源码直接启动的裸可执行文件可以读历史。要从菜单执行系统采集器的管理员操作，请使用打包后的 WattsUp。
- SwiftPM 包含 WidgetKit 小组件目标。DMG 提供菜单栏应用和采集器，小组件需嵌入签名后的 WidgetKit 宿主。

## 卸载

先在 WattsUp 设置中卸载守护采集器，再把应用移入废纸篓。卸载会保留已有采样。也可从源码目录运行以下命令。

```bash
sudo ./scripts/manage-daemon.sh uninstall
```
