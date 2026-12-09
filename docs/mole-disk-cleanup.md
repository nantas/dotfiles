# Mole 与 macOS 系统盘清理

macOS 系统盘的容量盘点与受控清理用 [Mole](https://mole.fit)
（`bootstrap/macos.Brewfile` 里的 `brew "mole"`）。以下是 Mole v1.76.0 在
Apple Silicon macOS 上驱动 agent 做磁盘审计的实测结论。工作流入口见
`.pi/prompts/disk-cleanup.md`（`/disk-cleanup`）。

## JSON 模式

- `mo status --json </dev/null`：稳定。输出磁盘数组，按 `external` 字段区分内外置；
  内部盘读 `used` / `total` / `purgeable`。这是容量基线的唯一可信来源。
- 无参 `mo analyze --json`：**不可当系统盘分布真值**。结果标 `partial`（扫描超时截断），
  会混入外置盘条目，Home / User Library 可能报 unavailable，且 `~/.Trash` 等受保护目录会报 operation not permitted。
- 定向钻取：`mo analyze --json <path> </dev/null` 对单个子树可靠。避开 `~`、
  `~/Library`、`~/Library/Containers` 这类宽根，它们容易触发超时或 TCC 拦截。

## 清理预览（dry-run）

- `mo clean / purge / installer / slim / optimize` 的 `--dry-run` 没有 JSON 输出，
  只有人读文本。跑的时候加 `NO_COLOR=1` 和 `</dev/null`，避免 TUI 初始化和 ANSI 色码
  污染 agent 解析。
- `mo purge` 会把外置盘条目（`/Volumes/*`）混在同一个列表里，agent 要自己拆分，
  只对内部盘条目归类。
- 运行中的应用会被 `mo slim` 跳过并标注，不会强杀。
- 部分 `would clean` 项不给体积数字（如包缓存 `~/.cache/uv`、`~/.bun/install/cache`、
`~/go/pkg/mod`），`~/.cargo/registry` 只有部分被计入。这些用只读
  `du -sh` 补查。
- 已知盲区：`~/Library/Caches/ms-playwright`、`/Library/Updates`、`~/Downloads` 里的旧构建包等大项 Mole 不一定列出，
  盘点时要主动 `du -sh` 兜底。

## mo slim 的约束

`mo slim` 非 TTY 下不能交互运行。安全调用不变式由其内部 `slim.sh` 保证：克隆应用包、
`lipo` 剔除 `x86_64`、`codesign --verify --deep --strict` 校验签名与 signing team 未变、`spctl --assess`
过 Gatekeeper、跳过运行中应用、原包移入废纸篓（可恢复）。**禁止绕过这套流程原地直接
`lipo`**：签名校验失败的应用会直接打不开，没有废纸篓兜底。

## macOS 系统边界

- **SIP**：`/Library/Updates` 带 `restricted` 标志，SIP 开启期间 root 也删不掉。
  如实标注即可，不要尝试绕过。
- **沙盒应用存根**：已卸载沙盒应用在 `~/Library/Containers` 里可能只剩 4 KB 的
  `.com.apple.containermanagerd.metadata.plist`，删除报 `Operation not permitted`，
  这是容器管理服务的保护，体积可忽略，不动。
- **root 级孤儿守护进程**（以通用 Docker Desktop 卸载残留为例）：
  `/Library/LaunchDaemons/com.docker.vmnetd` 与 `com.docker.socket`、
  `/var/run/*docker*.sock`、`/usr/local/bin/*docker*` 可能在应用删除后遗留。
  清理要用户手动执行：

  ```bash
  sudo launchctl bootout system /Library/LaunchDaemons/com.docker.vmnetd.plist 2>/dev/null || true
  sudo launchctl bootout system /Library/LaunchDaemons/com.docker.socket.plist 2>/dev/null || true
  sudo rm -f /Library/LaunchDaemons/com.docker.{vmnetd,socket}.plist
  sudo rm -f /Library/PrivilegedHelperTools/com.docker.*   # 若存在
  sudo rm -f /var/run/*docker*.sock /usr/local/bin/*docker*
  ```

  之后用 `pgrep`、`launchctl print` 与路径复检归零。agent 不做交互提权。
- **失效登录项**：`mo optimize --dry-run` 能检出对应应用已不存在的登录项。移除用
  `osascript -e 'tell application "System Events" to delete login item "<name>"'`，
  随后用 `osascript` 与 `sfltool dumpbtm` 复检。
