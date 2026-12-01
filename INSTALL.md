# WattsUp 安装指南

## 快速安装

### 1. 打开 DMG
```bash
open .build/WattsUp-0.1.0.dmg
```

### 2. 拖拽安装
将 **WattsUp.app** 拖到 **Applications** 文件夹

### 3. 启动应用
从 Applications 或 Launchpad 启动 **WattsUp**

### 4. 安装 Daemon（可选）
首次启动后：
1. 点击菜单栏的闪电图标
2. 点击右上角的齿轮图标 ⚙️
3. 在 **Daemon** 部分，点击 **Install Daemon**
4. 输入管理员密码确认

Daemon 会在后台运行，收集功耗数据。安装后会默认开机自启。

## 功能说明

### 菜单栏
- **实时功率**：显示当前 SoC 功耗（瓦特）
- **Overview Tab**：当前功率、组件分解、能耗汇总
- **Detail Tab**：历史趋势图（1h/24h/7d/30d）

### Settings 配置
- **Time Range**：选择显示时间范围
- **Data Retention**：设置数据保留天数（1-365）
- **Daemon Management**：
  - 查看 daemon 状态（Running/Stopped/Not Installed）
  - 手动启停 daemon
  - 切换开机自启
  - 卸载 daemon
- **Clear Data**：清空所有历史数据

### 桌面小组件
安装 app 后，可以添加桌面小组件：
1. 右键点击桌面 → 编辑小组件
2. 找到 **WattsUp**
3. 拖到桌面（支持 small 和 medium 尺寸）

## 卸载

### 方法 1：从 App 内卸载
1. 打开 WattsUp
2. 进入 Settings
3. 点击 **Uninstall Daemon**

### 方法 2：手动卸载
```bash
# 停止 daemon
sudo launchctl unload /Library/LaunchDaemons/com.wattsup.daemon.plist
sudo killall wattsup-daemon

# 删除文件
sudo rm -f /usr/local/bin/wattsup-daemon
sudo rm -f /Library/LaunchDaemons/com.wattsup.daemon.plist

# 删除 App
rm -rf /Applications/WattsUp.app

# 可选：删除数据
sudo rm -rf "/Library/Application Support/WattsUp"
```

## 故障排除

### App 无法启动
- 确保 macOS 版本 >= 14.0
- 确保是 Apple Silicon（M1/M2/M3/M4）
- 检查是否从 DMG 正确拖拽到 Applications

### Daemon 无法安装
- 确保有管理员权限
- 检查 `/usr/local/bin/` 是否可写
- 查看控制台日志：`log show --predicate 'process == "wattsup-daemon"'`

### 没有数据显示
- 确认 daemon 正在运行（Settings 中查看状态）
- 等待几秒钟让 daemon 收集数据
- 检查数据目录：`/Library/Application Support/WattsUp/samples/`

### 小组件找不到
- 重启 Widget 服务：`killall WidgetKit`
- 确保 App 已启动至少一次
- 重新添加小组件

## 技术细节

### 数据来源
使用 macOS 内置的 `powermetrics` 工具读取 Apple Silicon 传感器：
- CPU Power：总 CPU 功耗
- GPU Power：图形处理器功耗
- ANE Power：神经网络引擎功耗
- DRAM Power：内存功耗（部分机型）

### 存储位置
- App：`/Applications/WattsUp.app`
- Daemon：`/usr/local/bin/wattsup-daemon`
- 数据：`/Library/Application Support/WattsUp/samples/`
- 配置：`/Library/LaunchDaemons/com.wattsup.daemon.plist`

### 性能影响
- CPU：< 3%（采样时）
- 内存：~25MB（App + Daemon）
- 存储：~1MB/天（5秒间隔）

---

**享受监控你的 Apple Silicon 功耗吧！⚡**
