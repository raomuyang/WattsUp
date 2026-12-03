# WattsUp

[English](README.md) · [简体中文](README_ZH.md)

WattsUp 是一款面向 Apple Silicon Mac 的原生菜单栏功耗监测工具。它基于 macOS 本地 `powermetrics` 硬件遥测数据，实时展示芯片功率、硬件分项占比、累计电量与电费估算，全程离线运行。

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Apple Silicon](https://img.shields.io/badge/Apple-Silicon-orange)
![License](https://img.shields.io/badge/license-MIT-green)

---

## 快速上手与安装

**系统要求：** Apple Silicon Mac（M1 / M2 / M3 / M4 系列），macOS 14 (Sonoma) 及以上。

1. **下载安装：** 从 [Releases](../../releases) 下载最新的 `.dmg` 安装包，打开后将 **WattsUp.app** 拖入 **Applications（应用程序）**。
2. **首次打开（未公证应用说明）：** 当前安装包仅作本地签名、未经 Apple 公证。若首次打开遇到 macOS 门禁拦截，可右键点击 **WattsUp.app** 选择 **打开**（较新版本 macOS 如仍提示，可在 **系统设置 → 隐私与安全性** 底部点击 **仍要打开**），或在终端执行一行命令：
   ```bash
   xattr -dr com.apple.quarantine /Applications/WattsUp.app
   ```
3. **开启守护采集器：** 启动 WattsUp 后点击菜单栏图标，点右上角齿轮进入 **设置**，在 **守护采集器** 一栏点击 **安装** 并输入管理员密码。稍等数秒，底栏亮起绿灯显示 **正在采集** 即可看到实时功耗与历史统计。

### 从源码构建

```bash
./build.sh
./scripts/package.sh
```

更多命令行安装与排障说明见 [INSTALL.md](INSTALL.md)。

---

## 界面与功能

### 概览（深色 / 浅色模式）

支持按 **今天 / 7 天 / 30 天 / 全部** 查看平均功率、峰值、累计电量（Wh / kWh）、估算电费与监测覆盖率。堆叠柱状图可在 **功率 / 电量 / 电费** 三种指标间切换，并支持按 **硬件分项（CPU / GPU / ANE / DRAM）** 或 **时段分布** 分组。自动适配系统深浅色外观，也可点击顶栏按钮展开为可自由缩放的独立窗口。

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/zh/overview.png" width="380" alt="WattsUp 概览深色模式" />
      <br /><sub>概览 — 深色模式</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/zh/overview-light.png" width="380" alt="WattsUp 概览浅色模式" />
      <br /><sub>概览 — 浅色模式</sub>
    </td>
  </tr>
</table>

### 明细与电费账本

- **明细：** 交互式 **功率波形** 支持悬停查看任意时刻读数、按硬件域单独筛选，并展示真实采样最低值、时间加权均值与采样峰值；下方附带 **近 28 天星期 × 时段热力图**，一眼看清每周高负载规律。
- **账本：** 自动记录超过阈值的 **高功耗事件**（持续时长、峰值功率、主要耗电模块及累计电量），基于近 7 天已监测日期推算 **月末电费预测** 与年化估算，并支持一键导出每日明细为 **CSV** 或 **Markdown** 报告。

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/zh/detail.png" width="380" alt="WattsUp 明细功率波形与28天热力图" />
      <br /><sub>明细 — 功率波形与 28 天热力图</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/zh/ledger.png" width="380" alt="WattsUp 账本月度电费预测与高功耗事件" />
      <br /><sub>账本 — 月度电费预测与高功耗事件</sub>
    </td>
  </tr>
</table>

### 设置与菜单栏形态

<table>
  <tr>
    <td align="center" width="48%">
      <img src="docs/images/zh/settings.png" width="360" alt="WattsUp 设置界面" />
    </td>
    <td valign="top" width="52%">
      <ul>
        <li><strong>数据与缓存：</strong> 直观展示原始采样、守护日志、聚合缓存与配置文件的磁盘占用，支持一键重建缓存或在 Finder 中打开目录。</li>
        <li><strong>3 种菜单栏显示形态：</strong> 可在 <strong>瓦数</strong>（闪电图标 + 实时功率）、<strong>状态色点</strong>（按负载自动变色）与 <strong>微型柱图</strong>（近 6 次采样趋势）间切换。</li>
        <li><strong>电价与基准校准：</strong> 自定义货币符号、每度电价、整机平台基础功耗，支持跟随系统 / English / 简体中文界面。</li>
        <li><strong>守护采集器管理：</strong> 持久化配置采样保留天数（7–365 天，默认 30 天）与高功耗峰值阈值，界面内直接启停、更新、截断日志或卸载采集器。</li>
      </ul>
    </td>
  </tr>
</table>

---

## 采集原理与精度说明

WattsUp 提供两种口径，可在面板右上角随时切换：

### 1. SoC 芯片遥测（默认口径 · 实测值）
- 后台轻量守护进程 `wattsup-daemon` 通过 macOS 原生 `/usr/bin/powermetrics` 的连续 `plist` 流（异常时自动回退文本解析）采集 Apple Silicon 芯片功耗域：**CPU**、**GPU**、**ANE** 以及硬件支持的 **DRAM**。CPU 总功耗已汇总各大小核簇，不会重复计入。
- 电量（`Wh`）基于每次采样的真实时间戳做 **时间加权梯形积分**，而不是简单乘以固定周期。
- **休眠不计入耗电：** 当电脑休眠或采样中断超过 `max(30 秒, 5 × 采样间隔)` 时，断档区间自动按 **0 Wh** 处理，并在面板的 **监测覆盖** 与中断次数中如实呈现。

### 2. 整机插座估算（可选口径 · 参考估算）
- 按如下模型换算墙插功耗：
  ```text
  整机估算功率 = (SoC 功耗 + 平台基础功耗) / 0.88
  ```
  其中 `0.88` 代表典型电源适配器转换效率，**平台基础功耗** 按 Apple Silicon 机型给出默认初值，也可在 **设置** 中对照物理功率计自行微调（`0–30 W`）。
- **软件边界说明：** 系统无法读取外接显示器、雷电/USB 外设功耗及屏幕亮度波动，因此「整机插座估算」仅作为校准后的参考值，不能替代物理智能插座实测。
- **笔记本电池放电读数：** 在支持的 MacBook 拔电使用时，WattsUp 会通过 macOS `IOKit`（`AppleSmartBattery`）单独读取电池实时放电瓦数，悬停顶栏电源图标即可查看。

---

## 隐私与安全

- **100% 本地离线：** 零网络请求、零账号登录、零统计埋点，所有数据完全保存在本机：
  - 原始逐日 JSONL 采样、配置与守护日志：`/Library/Application Support/WattsUp`
  - 可重建的聚合缓存：`~/Library/Caches/com.wattsup.app`
- **为什么需要管理员权限：**
  - macOS 系统限制只有 `root` 权限才能调用 `/usr/bin/powermetrics` 读取芯片硬件能耗计数器。
  - `wattsup-daemon` 职责极简：只负责运行 `powermetrics`、向 `/Library/Application Support/WattsUp` 写入每日采样、按保留天数清理过期文件，并在日志超过 **2 MiB** 时自动截断。它不监听任何网络端口，也不访问用户个人目录。
  - 安装脚本强制校验 `/usr/local/bin/wattsup-daemon` 与数据目录的 `root:wheel` 归属及写权限，并拒绝符号链接。
- **完全开源、随时可卸载：**
  - 代码以 [MIT 协议](LICENSE) 全量开源，可直接审计。
  - 在 **设置 → 守护采集器** 中点击 **卸载** 即可停止并移除后台服务（默认保留历史采样），随后将 **WattsUp.app** 移入废纸篓即可。
  - 如需一并彻底清除历史采样与缓存：
    ```bash
    sudo rm -rf "/Library/Application Support/WattsUp"
    rm -rf "$HOME/Library/Caches/com.wattsup.app"
    ```

---

## 许可证

[MIT](LICENSE)
