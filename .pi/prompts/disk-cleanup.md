---
description: 用 Mole 盘点 macOS 系统盘占用并按偏好执行受控清理
argument-hint: "[焦点目录或清理范围]"
---

盘点 macOS 系统盘占用，输出分层清单，等我逐项授权后再执行删除。
只作用于内部系统盘。Mole CLI 的行为与 macOS 系统边界详见
[`docs/mole-disk-cleanup.md`](../../docs/mole-disk-cleanup.md)。

## 本次焦点

${@:-（未指定，执行完整只读盘点并等待授权）}

## 0. 边界与原则

- 先只读盘点，输出分层清单后**等我逐项授权**，绝不擅自删除。
- 「没提到的先不动」：只清理我明确点名的精确路径。禁止擅自跑无范围的
  `mo clean` / `mo purge` / `mo installer`。
- 不强杀正在运行的桌面应用。涉及 `sudo` 或 SIP 保护项时不绕过、不交互提权，
  只给出可复制的命令，我执行后你再复检。

## 1. 只读盘点

### 1.1 容量基线

```bash
mo status --json </dev/null      # 过滤 external == false，读 used / total / purgeable
df -h /
tmutil listlocalsnapshots /
```

### 1.2 占用钻取

无参 `mo analyze --json` 的总览不可当系统盘分布真值：结果会 `partial`、混入外置盘，
且 Home / User Library 可能 `unavailable`。改对重点系统盘子树定向执行：

```bash
mo analyze --json <path> </dev/null
```

避开 `~`、`~/Library`、`~/Library/Containers` 这类易超时的宽根。

### 1.3 清理预览

```bash
NO_COLOR=1 mo clean --dry-run </dev/null
NO_COLOR=1 mo purge --dry-run </dev/null
NO_COLOR=1 mo installer --dry-run </dev/null
NO_COLOR=1 mo slim --dry-run </dev/null
NO_COLOR=1 mo optimize --dry-run </dev/null
```

要求：

- 把 `mo purge` 输出里的外置 `/Volumes/*` 条目拆出去，只盘内部盘。
- Mole 未统计体积或漏报的大项，用只读 `du -sh` 补查，例如 `would clean` 包缓存
  （`~/.cache/uv`、`~/.bun/install/cache`、`~/go/pkg/mod`、`~/.cargo/registry`）、
  `~/Library/Caches/ms-playwright`、`/Library/Updates`、`~/Downloads/*.apk`。

## 2. 分层清单与用户偏好

以下分类**仅用于归类展示，不自动删除**。

### 2.1 通常倾向清理（优先列出待确认）

- `~/Downloads` 里的遗留安装包（`.dmg` / `.pkg` / `.iso` / `.xip` / 安装类 `.zip`）
  与旧构建包（如 `.apk`）；保留业务压缩包、日志、证书与用户文档。
- 系统盘上的 Rust 构建 `target/` 目录，以及我明确放弃的独立实验 / 克隆子目录。
- Gradle 全局缓存（`~/.gradle/caches`）。
- Universal App 剔除 Intel（`x86_64`）代码，走 Mole 原生 `slim` 校验流程，跳过运行中应用。
- 已卸载或停用工具的完整运行数据与残留（如 Docker 用户容器 / 配置 / 守护进程残留、
  不再使用的本地 CLI / AI 工具运行目录）；同名源码仓库默认保留，需单独确认。
- 多版本大型引擎或 SDK 中的旧版本（如旧版 Unity Editor），保留当前在用版本与管理工具。
- `mo optimize --dry-run` 检出的已失效登录项（对应应用已不存在）。

### 2.2 默认倾向保留（未明确点名一律不动）

- Python 虚拟环境（`.venv`）。
- 活跃开发仓库与工具链扩展的 `node_modules`。
- 活跃源码仓库、项目资产及当前在用引擎版本。
- 当前正在运行的桌面应用：不强杀，跳过并提示我退出后再瘦身。

### 2.3 系统限制与提权项（如实标注，不绕过）

- 带 SIP `restricted` 标志的系统更新缓存（如 `/Library/Updates`）：SIP 开启期间不可删除。
- root 级残留（`/Library/LaunchDaemons/*`、`/Library/PrivilegedHelperTools/*`、
  `/var/run/*.sock`、`/usr/local/bin/*` 悬空软链）：列出清单与
  `sudo launchctl bootout` / `sudo rm` 命令，待我执行后复检。

## 3. 受控执行

- 仅对我明确授权的精确路径执行删除；删除前确认非空、无误匹配、对应进程未运行。
- Universal App 瘦身必须复用 Mole 原生 `slim` 流程（克隆、`lipo`、
  `codesign --verify --deep --strict`、`spctl --assess`、跳过运行中应用、
  原包移入废纸篓），禁止原地直接 `lipo`。
- 移除失效登录项：

  ```bash
  osascript -e 'tell application "System Events" to delete login item "<name>"'
  ```

  随后用 `osascript` 与 `sfltool dumpbtm` 复检。

## 4. 核验与汇报

- 对比清理前后的 `df -h /` 与 `mo status --json` 内部盘变化。
- 核验授权路径已不存在、明确要求保留的路径未受影响。
- 若执行了 `mo slim`：提醒我确认应用正常后再清空废纸篓。
- 若我手动执行了 `sudo` 守护进程清理：复检 `pgrep`、`launchctl print` 与残留文件路径归零。
