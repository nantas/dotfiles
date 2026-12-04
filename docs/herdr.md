# Herdr app 与 herdr-core

两个程序，一套 daemon：

| 程序 | 来源 | 作用 | 连哪个 daemon |
| --- | --- | --- | --- |
| `herdr-core` | 上游发布，装进 `~/.local/share/herdr-core/versions/<hash>/`、`current` 指过去；命令 `herdr-core` 与 `hc` | daemon + CLI：会话、pane、agent 检测 | 自己就是 server |
| `herdr-app` | macOS cask `herdr-app`（`/Applications/Herdr.app`）；Linux 上游 install（`~/.local/share/herdr-app`） | 桌面窗口：spaces、tabs、layouts、mods | 只连 `herdr-core` |

`herdr-app` 是 `herdr-core` 的窗口。本仓库托管 `herdr-app` 的配置。
`herdr-core` 的二进制、状态与配置保留在各机器本地，不归这里管。

历史上还有两个程序，2026 年 11 月已卸载，本仓库不再安装或托管它们：`herdr` 0.9.5（Herdr 1，
自带 daemon 的 TUI）与 Sheprd（原 Herdr UI / `herdr-gpui`，`so.pen.herdr-gpui`）。`herdr-core`
是另一个 daemon（Herdr 2），与它们不共享会话，`herdr` 与 Sheprd 的目录、pi 集成扩展与 skill
都已清除。

## 本机 hc 与局域网终端

本机 macOS 通过 `PATH` 调用 `hc`，连接本机运行的 herdr-core。当前使用默认 CLI 配置，
`~/.config/herdr-core/config.toml` 未创建。远端机器通过 SSH 注册到本机 core。家里和公司
各有一组终端，换网络后先查看当前可连接的机器，再选终端。

```sh
command -v hc
hc -V
hc server status
hc machine ls
hc ls
```

`hc server status` 显示本机 core 的版本和运行状态。`hc machine ls` 显示已注册机器的
`name`、SSH 目标 `target` 和连接状态 `state`。`hc ls` 列出本机与已连接远端的活动终端。

已注册的机器显示 `connected` 时，用 `name` 执行一次性命令，或从 `hc ls` 复制远端终端地址来接入。
下面的变量分别填入当场查到的机器名和终端地址。

```sh
hc exec --on "$machine" uname -s
hc exec --on "$machine" hc server status
hc attach "$terminal"
```

要添加局域网里的新机器，将 `ssh_target` 设为可用的 SSH Host 别名或 `用户@主机`，
将 `machine` 设为本机用于识别它的名称。先配置 SSH 公钥登录，再运行以下命令。

```sh
hc machine add --name "$machine" "$ssh_target"
hc machine ls
hc exec --on "$machine" uname -s
```

`hc machine ls` 只列出已经注册的机器。连接失败时，先按列表里的 `target` 核对当前网络和 SSH
登录是否可用。命令和本机配置选项可用 `hc --skill` 查询。

### 通过 SSH 连接 VPS 的指定 session

用 VPS 的 SSH 账号和公网地址组成 `ssh_target`，用远端 herdr-core 的 session 名设置
`hc_session`。SSH 账号决定远端命令以哪个用户运行，`--session` 决定连接该用户的哪套终端。

```sh
ssh_target='<ssh-user>@<vps-ip>'
hc_session='<session-name>'
ssh -o BatchMode=yes "$ssh_target" id -un
hc machine add "$ssh_target" --session "$hc_session"
hc machine ls
```

在 `hc machine ls` 核对新条目的 `target`、`session` 和 `state`。显示 `connected` 后，
用列表里的 `name` 运行 `hc exec --on "$machine" id -un`，确认远端身份。
更换 SSH 账号或 session 时，先用 `hc machine rm "$old_machine"` 移除旧条目，再按上面的命令添加。
移除连接条目后，旧 session 的终端仍在 VPS 上运行。

## 安装

| 平台 | `herdr-app` |
| --- | --- |
| macOS | cask `herdr-app`（`bootstrap/macos.sh` 的 `CASKS`） |
| Linux | `curl -fsSL https://releases.herdr.dev/app/install.sh \| sh`（`run_onchange_before_14-herdr.sh.tmpl`） |
| Windows | `irm https://releases.herdr.dev/app/install.ps1 \| iex`（`bootstrap/windows.bat` 的 `:HERDR_APP`） |

macOS 的 cask 是 arm64-only：Intel Mac 得自己从源码构建。

Linux 与 Windows 的安装器都是 per-user 的：二进制落进 `~/.local/bin`（macOS 的 app 落
`/Applications/Herdr.app`），不碰 `sudo`、不写 shell rc（`PATH` 里没有时只打印一句提示）。所以
Linux 那份走 `run_onchange_before_14-herdr.sh.tmpl`，与 scrapling、dev-runtimes 同层；Windows
那份同样 per-user（`%LOCALAPPDATA%\Programs\herdr-app`），进 `:HERDR_APP`。

装过之后本仓库不再代劳升级：`herdr-app` 归它自己的应用内更新器，macOS 侧 Homebrew 那份跑
`brew upgrade --cask`。所以 `run_onchange_before_14-herdr.sh.tmpl` 在 `command -v herdr-app`
为空时才下载，重跑 bootstrap 也不会乱动已装的版本。

## Windows：core 的启动机制（实测）

Windows 上 core 没有独立的开机自启：`hc server` 只有 `start|stop|status|restart`，
`herdr-core serve` 没有安装为服务的参数，`keeps_running_after_logout` 在 Windows 上恒为
`null`（linger 是 Linux/systemd 的事）。core 由 herdr-app 在启动时拉起，父子链是
`herdr-app.exe → herdr-core connect → herdr-core serve → herdr-core hold`。

因此登录后让 core 起来的办法是让 herdr-app 随登录启动。但上游的 `install.ps1`（app 与 core
两份）都不写启动文件夹、不写 `HKCU\...\Run`，`herdr-app.exe` 本体也不含开机自启开关。
实测（prismaticbridge）：`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\herdr-app.lnk`
是**手工放置**的，指向 `%LOCALAPPDATA%\Programs\herdr-app\herdr-app.exe`、无参数，重装
app 不会重建，本仓库目前不托管它；core 在登录后约一秒内起来。

### 不要从 SSH 拉 core

从 SSH 拉起 core 会被拒绝，报错大意：
> refusing to start an elevated Windows core over SSH while this user has a desktop session

原因：管理员账户经 OpenSSH 得到高完整性令牌、会话落在 Session 0，这样起的 core 其命名管道
ACL 会挡住 Session 1 里中完整性的 herdr-app。这条守卫只在「没有可连接的 core、hc 想自己起
一个」时触发；core 已在时 `hc exec --on <machine>` 直接连上。上游给出的补救是在那台机器的
普通桌面终端里打开 Herdr 或运行 `hc server start`。只有 headless Windows 才允许经 SSH 起 core。

同样不要用计划任务 `onstart` 或在 Session 0 起 core（与上面的 elevated 拒绝同一类问题），
也不要在启动文件夹再放一个 core 的快捷方式去和 app 抢 `core.lock`。

### 路径与当前状态

core 的日志与状态实际在 `%LOCALAPPDATA%\herdr-core\default\`（`core.log`、`core.lock`、
`terminals.json`、`peers.json`），与 Linux 的 `~/.local/state/herdr-core/` 布局不同。

## 配置文件

`herdr-app` 的 home 三家一致。`src/mods.rs` 的 `app_dir()` 是 `$HERDR_APP_HOME`，否则
`$XDG_CONFIG_HOME/herdr-app`，否则 `~/.config/herdr-app`，没有 Windows 特例。所以
`dot_config/herdr-app/` 一份源就够，`.chezmoiignore` 不需要排它。

| 文件 | 权限 | 位置 | 谁写 |
| --- | --- | --- | --- |
| `settings.json` | 0644 | 三平台 `~/.config/herdr-app/` | Herdr app：Settings 保存时自动写，保存即热重载 |
| `themes/<name>.json` | 0644 | 三平台 `~/.config/herdr-app/themes/` | 自己写；`atom-one-dark.json`、`win98.json` 由 app 重写 |
| `layouts/<name>.json` | 0644 | 三平台 `~/.config/herdr-app/layouts/` | 内置的 `main`、`terminals`、`win98` 每次启动整份替换；`terminals-one-half-dark.json`、`main-mine.json` 是源里的 clone |

其余的运行时产物不托管：

- `~/.local/state/herdr-core/` —— daemon 的会话与 agent 检测状态
- `~/.config/herdr-app/` 下的 `AGENTS.md`、`keys.json`、`frame/`、`view.json`、
  `shared.json`、`data/`、`seen.json`、`installed.json`、`window.json`、`windows.json`
  —— 生成物或点击状态。`layouts/.state/<name>.json` 记的是尺寸、显示/隐藏与**主题选择**，
  文档原文是 don't edit those files。`mods/` 整个目录都不在源里：上游 mod 每次启动整份
  替换，自定义的三个由 `run_after_16-herdr-mods.{sh,ps1}.tmpl` 从它们自己的
  仓库装（见下）；`mods/<name>/gpui-kit.d.ts`（每次启动重写）与 `jsconfig.json`（首次生成）由 app 写

受管文件由程序回写：Herdr app 的 Settings 与主题选择器写 `settings.json` 和 `layouts/.state/`。
所以 `chezmoi apply` 覆盖掉 GUI 里的改动是正常现象——**要留下的设置必须写回源**：在 GUI 里
试好后跑 `chezmoi add`，或者直接改源再 apply。保存即热重载，不用重启。

源路径：

```
dot_config/herdr-app/settings.json.tmpl
  → ~/.config/herdr-app/settings.json                  (三平台)

dot_config/herdr-app/themes/one-half-dark.json
  → ~/.config/herdr-app/themes/one-half-dark.json      (三平台)

dot_config/herdr-app/layouts/terminals-one-half-dark.json
  → ~/.config/herdr-app/layouts/terminals-one-half-dark.json   (三平台)

dot_config/herdr-app/layouts/main-mine.json
  → ~/.config/herdr-app/layouts/main-mine.json         (三平台)

```

`main-mine` 是 `main` 的 clone，把 sidebar 的 spaces/agents 指向 `sidebar-spaces`、
`sidebar-agents`，并加入 `pane-header` mod。当前用哪份 layout 记在 `shared.json`（点击状态），不归源管，
但 `run_after_16-herdr-mods.{sh,ps1}.tmpl` 会在第一次 apply 时把它从 `main` 补成
`main-mine`（见下），所以新机器不用再手动切。

## Sidebar mods：真源在它们自己的仓库

`main-mine` 用到的三个 mod 不在本仓库里，真源是
[jwu/herdr-sidebar-mods](https://github.com/jwu/herdr-sidebar-mods)：

| Mod | 作用 |
| --- | --- |
| `sidebar-spaces` | 机器头的 CPU sparkline / 内存 meter、工作区的 git tail（branch ▸ remote）、状态图标、紫色选中 |
| `sidebar-agents` | 状态图标前置、2px 行距、同样的紫色选中 |
| `pane-header` | 显示程序图标、名称、终端 ID 与工作目录，支持复制地址，以及从子终端返回父终端 |

机器装哪个版本由 `.chezmoidata.toml` 的 `herdr.sidebarModsRev` 决定，默认 `main`：
每次 apply 都从 `codeload.github.com/jwu/herdr-sidebar-mods/tar.gz/<REV>` 取一次包，
所以 push 之后下一次 apply 就跟上，几台机器始终同版。`run_after_16-herdr-mods.sh.tmpl`
管 macOS / Linux，`run_after_16-herdr-mods.ps1.tmpl` 管 Windows；两者解开后落到
`~/.config/herdr-app/mods/`。解包后比较三个模块目录，内容一致就跳过安装。
成功取包后仍会清理早先的 `spaces-mine` / `agents-mine`。headless 机器跳过（没有窗口可画）。

用 `run_` 而不是 `run_onchange_`：onchange 只在模板内容变化时执行，跟 `main` 就再也
不会重跑。代价是每次 apply 走一次网络（curl `--connect-timeout 10 --max-time 90`）；
连不上时脚本保留已装的副本、只打一行警告，apply 照常完成。想钉住某一版，把
`sidebarModsRev` 填成 SHA 即可，机制不变。

不用 `github.com/.../archive/<REV>.tar.gz`：它只回一个 302，而某些网络下
`github.com:443` 正好不通、`codeload.github.com` 通，于是同一条 URL 在一台机器上成功、
另一台上 `curl: (28) Connection timed out`。codeload 的归档目录名仍是
`herdr-sidebar-mods-<REV>/`，两个脚本的路径拼接不变。

Windows 那一份走 `.ps1` 而不是 `bootstrap/windows.bat`：chezmoi 按脚本扩展名选解释器，
PATH 上有 `pwsh` 就用它，否则回退到系统自带的 `powershell.exe 5.1`，所以不需要 bash，
也不需要往装机脚本里再塞一份会漂移的拷贝。脚本内部用 Windows 10 1803+ 自带的
`curl.exe` + `tar.exe` 取包，语义与 bash 那份一致：每次 apply 都能自愈。

但那两个工具**不能按名字裸调**：从 Git Bash / MSYS 启动 chezmoi 时，PATH 上
`C:\Program Files\Git\usr\bin\tar.exe`（GNU tar）排在 System32 之前，它把 `-C C:\Users\…`
的盘符当成远程主机，直接报 `tar (child): Cannot connect to C: resolve failed`，解开的是
半截空文件，脚本抛 `tar exited 2`。所以两边都写死成
`Join-Path $env:SystemRoot 'System32\{curl,tar}.exe'`。

改 mod 的流程：在 `jwu/herdr-sidebar-mods` 里改、push，之后任意机器下一次
`chezmoi apply` 就装上那一版，不必再动本仓库。想立刻生效又不想跑整个 apply，可以
只渲染并执行这个脚本：

```sh
cd ~/bin/dotfiles
chezmoi execute-template < run_after_16-herdr-mods.sh.tmpl | bash
```

本机正在开发这一版时，直接把仓库里的 `mods/sidebar-*` 和 `mods/pane-header` cp 到
`~/.config/herdr-app/mods/` 覆盖即可；下一次 apply 会用远端 `main` 把本地覆盖回去。

### 查本机装的是哪一版

本机没有任何可读的版本记录：`mods/sidebar-*/mod.json` 只有 `place` 与 `title`，
`~/.config/herdr-app/installed.json` 存的是内容哈希，`~/.local/state/herdr-sidebar-mods/`
里只有 `layout-initialized` 标记。所以版本只能靠「磁盘上的文件 vs 上游 tag」比对：

```sh
for m in sidebar-agents sidebar-spaces; do
  shasum -a 256 ~/.config/herdr-app/mods/$m/main.js
done
```

再拿同一份文件在不同 tag 下的哈希对照（tag 不可变，所以下表一直有效）：

| tag | `sidebar-agents/main.js` | `sidebar-spaces/main.js` |
| --- | --- | --- |
| v0.1.0 | `ad49c449a0b99bdafa4d56b601a2a569c10f5bf5586b290fe6e92437563d6028` | `a365ccf28b5063c855ebcc61deb53265a61ba9734e8ec4cf278336cee0ec9007` |
| v0.2.0 | `ea3d93bc98f7cf41b790c241220c27700bf6ca21737ebc3195876c6f192e8e91` | `23b112146fc8b80c28a15c38e9737c1ae86a6bb84511f3824256e1e481a6671e` |
| v0.3.0 | `369e5e708a374b959d3a87c9c5638e8f3ce055191747c42e751d313bc777599c` | `b21972b045407a183d66766c3583e6c121fd9c85a30057fe7e6a5ed40618f10c` |

两个文件都对上同一个 tag 才是那一版；只对上其中一个，说明本地那份被手改过。取某个
ref 的文件哈希不必 clone：

```sh
curl -fsSL https://raw.githubusercontent.com/jwu/herdr-sidebar-mods/main/mods/sidebar-agents/main.js | shasum -a 256
```

「上次 apply 成功过」不等于「现在是最新」：安装只发生在 apply 那一刻，`main` 之后又
push 就等于落后。2026-11-23 实测过一次——01:57 的 apply 装到当时 `main`（v0.1.0，提交
`64819d584400`），02:07 比对确认「与远端一致」为真；v0.2.0 在 02:46 才发，本机就一直
停在 v0.1.0，直到 03:03 手动跑了一次安装脚本才跟上；同日 03:14 上游又发 v0.3.0，
11:20 的那次整机 apply 就自己装上了。判据只能是「现在磁盘的哈希 vs
上游现在的 `main`」，中间没有自动轮询，也没有后台更新。

想钉版本时补一句：`sidebarModsRev` 填 tag 名会让脚本报 `missing a mod` 退出。脚本按
`herdr-sidebar-mods-$REV/mods` 拼解包路径，而 GitHub 对 tag `v0.2.0` 的归档顶层目录叫
`herdr-sidebar-mods-0.2.0`（`v` 被吃掉），于是 `$SRC/sidebar-*/main.js` 找不到。填完整
commit SHA 没有这个问题，归档目录就是 `herdr-sidebar-mods-<SHA>/`。

## 让 layout 自己切过去

`shared.json` 混着 `layout`、`space.colors`、`workspace.panels`、`frame.welcomed` 这些
点击状态，app 每次操作都整份回写。所以它不能进源：托管会让每次 apply 都撤销 GUI 里的
改动，`chezmoi diff` 也永远非空。代价是源里没有声明式的位置说「这台机器用 `main-mine`」，
新机器就停在 app 默认的 `main`，定制侧栏看起来像没装。

两个 mod 脚本在拉包之前先补这一次：`shared.json` 存在、`layout` 为 `main`、且
`~/.local/state/herdr-sidebar-mods/layout-initialized` 不存在时，把 `layout` 改成
`main-mine` 并建标记。窗口正开着时还会走 `herdr-app do layout.switch`，否则它内存里的
`main` 会把文件盖回去。标记保证只做一次——之后你在 GUI 里切到 `terminals`、`win98` 或切回
`main`，apply 都不会再动它。`shared.json` 还不存在（app 首次启动前）时不写、也不建标记，
留给下一次 apply；读不懂 JSON 或 `jq` 缺失同样不建标记，失败也不影响装包。

## Herdr app：settings.json 与主题

`~/.config/herdr-app/settings.json` 是「这个人」的偏好，不是某个 layout 的外观：

```json
{
  "zoom": 1,
  "sounds": { "enabled": true },
  "font": "FiraMono Nerd Font",
  "font_size": 15,
  "font_ligatures": false,
  "ui_font": "PingFang SC",
  "minimum_contrast": 1,
  "appearance": "dark",
  "theme": "one-half-dark"
}
```

- `theme` 是主题名，或 `{ "light": ..., "dark": ... }` 跟随系统 / `appearance`。这里写单名，
  配合 `appearance = "dark"` 固定暗色
- 主题的解析顺序是 layout 的 `theme` → `settings.json` 的 `theme` → 内置 `graphite` / `paper`
- GUI 的主题选择器会绕过这套优先级：选中的值写进 `layouts/.state/<layout>.json` 的
  `theme` 字段，**覆盖任何 layout 与 settings**，而且那个文件是点击状态，不托管、不该手改。
  新机器没有 `.state`，所以源里的 `theme` 会生效
- `font` / `font_size` 是终端字体（px @ zoom 1），`ui_font` 是 mods 画字用的字体。字体文件
  `.ttf` / `.otf` 放 `mods/<name>/fonts/` 或 home 下的 `fonts/`
- `minimum_contrast` 是终端文字对比度下限，`1` 是默认
- 没有 `fallback` 键：CJK 与图标的回退由 app 自己处理

### themes/*.json

```json
{
  "background": "#282c34",
  "foreground": "#abb2bf",
  "selection": "#3b3f4c",
  "cursor": "#dcdfe4",
  "ansi": ["#181a1f", "... 16 个"],
  "colors": { "canvas": "#21252b", "chrome": "#21252b", "...": "..." }
}
```

`background` / `foreground` / `selection` / `cursor` / `ansi` 是终端的部分；`colors` 覆盖面板
颜色（`canvas`、`chrome`、`surface`、`popover`、`raised`、`accent`、`working`、`blocked`、
`done` 等），不写就从前面几项推导。内置主题有 `graphite`、`ink`、`moss`（暗）与 `paper`
（亮），另有随包的两份文件 `atom-one-dark.json`、`win98.json`。**这两份会被 app 升级或重写**
（上游会把未编辑过的旧版换成可读性更好的颜色），所以不要纳进源；自己写的
`themes/<name>.json` 会原样保留。

源里这份 `one-half-dark.json` 取自 Ghostty 的 `One Half Dark` 加 `dot_config/ghostty/config`
里的 OneDark 覆盖，让 Herdr app 的终端底色与 Ghostty 一致：pi 的 `toolSuccessBg = bg_d =
#21252b`，终端底色要是 `#21252b`（Atom One Dark），工具块就像丢了背景；`#282c34` 才看得出。
`one-half-dark.json` 比 Ghostty 那份多一段 `colors`，让 Herdr app 的面板（侧栏、标题栏、
popover）也跟着 One Dark。

改主题颜色保存即热重载。GUI 里改完要 `chezmoi add` 回源，否则下一次 apply 会覆盖。

### 内置 layout 与 `terminals-one-half-dark`

`main`（Herdr）自己不带 look，所以 `settings.json` 的 `theme` 就是它的外观，新机器没有
`layouts/.state/` 时也是它。`terminals` 与 `win98` 各带自己的主题：前者 `graphite` 外加
一份 11 项 hex `colors`，后者是一整套 Win98 桌面（`#008080` 桌面底、`PxPlus IBM VGA 8x16`
像素字体、`terminal_opacity 0`）。

内置 layout 是只读的：每次启动整份替换，往 `layouts/terminals.json` 里写字会被挪成
`terminals-edited` 再还原。源要管主题就只能自己 clone 一份。`terminals-one-half-dark.json`
就是 `terminals` 的 clone（`cloned_from` 记着来源与版本）：结构不动，`theme` 换成
`one-half-dark`，并删掉 layout 自带的 `colors` 与 `background`——那两处 hex 的优先级高于
主题，留着的话换了 theme 也不变色。clone 不随上游升级：`terminals` 的结构变了要重新
clone。`win98` 不 clone，配色就是那套皮肤本身。

主题选择器（`app.theme`，或 Settings 里点）把值写进 `layouts/.state/<layout>.json` 的
`theme`，优先级高于 layout 与 `settings.json`，而且是永久的：一旦在那里留了值，源里的
`theme` 对这层就不再生效，直到把那个键删掉。所以源里不留点击状态，靠 `settings.json` 与
clone 的 layout 决定外观。`shared.json` 的 `layout`（当前用哪份）同样是点击状态、不托管，
新机器落在 `main`；只有 `run_after_16-herdr-mods` 的那一次初始化会把它补成 `main-mine`。

## 平台分派

`herdr-app` 的 `settings.json` 按平台分派，但只有两项：`font_size` 与 `ui_font`。

| 键 | macOS | Linux | Windows |
| --- | --- | --- | --- |
| `font` | FiraMono Nerd Font | FiraMono Nerd Font | FiraMono Nerd Font |
| `font_size` | 15 | 18（Ghostty 13.5pt @96dpi） | 16 |
| `ui_font` | PingFang SC | Noto Sans CJK SC | Microsoft YaHei UI |

`ui_font` 是 mods 画字用的字体，取的是 Obsidian 的界面字体：它的
`.obsidian/appearance.json` 写 `interfaceFontFamily =
"PingFang SC,Noto Sans CJK SC,Microsoft YaHei UI"`（monospace 才是
`FiraMono Nerd Font,...`）。herdr 按平台写单值，三项分别对到 macOS / Linux /
Windows。Linux 上的 `Noto Sans CJK SC` 又被本机 `fonts.conf` 重定向成
`Sarasa Gothic SC`（比例字体，见 `docs/fontconfig.md`），所以面板里的英文也不再是等宽。

herdr 的 `ui_font` 能接受逗号链（实测第一项生效），但平台已经分开，就没必要写整条。
macOS 面板字体仍是 Ghostty 的 `PingFang SC`（见 `dot_config/ghostty/config`）。终端字号不跟
Ghostty 的 16：app 里定成 15 后写回了源，免得下次 apply 盖回去。
Windows 上模板只把面板字体换成 `Microsoft YaHei UI`，字号沿用默认 16。

## 剪贴板：远端面板里的复制与粘贴

Herdr 只有一个剪贴板：**app 所在那台机器的系统剪贴板**。远端 Linux 面板里选中的文字，
要么经 herdr 自己的选区（`terminal.copy`）进去，要么由面板里的程序用 OSC 52 写进去，
两条路终点都是它；同时 Herdr **禁止 OSC 52 读取（`?`）**，Mac → Linux 粘贴必须由客户端
终端读取 Mac 剪贴板后发送。

- `terminal.copy` 只复制 **herdr 自己的选区**；没有选区时那个键原样交给程序。
- 程序接管鼠标时（pi 的 fullscreen、tmux 等），**普通拖选归程序**，按住 Shift 拖才是
  herdr 的选区。`copy_on_select` 默认开，选中松手即进剪贴板。
- `terminal.paste` 统一处理文本、复制文件和纯图片：剪贴板是文本时走 bracketed paste，
  只剩图片时自动退化成 `terminal.paste_image`（经 `hc put` 传到远端并贴出路径）。
- `terminal.paste_image`（默认绑在 `ctrl-v`）在剪贴板是纯文本时会把 `Ctrl+V` 原样透传给
  远端程序，导致远端程序去读 Linux 本机剪贴板而非 Mac 剪贴板。因此 macOS 侧统一只用
  `cmd-v`（`terminal.paste`），去掉 `ctrl-v: terminal.paste_image` 及 Linux 专用键
  `ctrl-shift-c/v`；本仓库通过 `run_onchange_after_17-herdr-keys.sh.tmpl` 在 macOS 上
  幂等地同步这项裁剪，不覆盖 `keys.json` 里的其余绑定。
- OSC 52 只在**有面板**的终端上被采纳。没有 pane 的后台终端（`hc run --bg` 那种）发出的
  序列会被丢掉，`herdr-app do terminal.peek --terminal <t>` 之后立刻生效。

### 远端 pi 的复制与全局同步策略

pi 在 fullscreen 模式接管鼠标，选中即复制，走 `copyToClipboard()`：Linux 上先试
`wl-copy` / `xclip`，成功就结束，**不再发 OSC 52**。OSC 52 只在「headless」或「有远端标记」
（`SSH_CONNECTION` / `SSH_CLIENT` / `MOSH_CONNECTION` / `PI_CLIPBOARD_OSC52=1`）时才补发。

herdr-core 不是从 ssh 会话起的，环境里没有 `SSH_*` 标记；而装了图形会话的机器（`WAYLAND_DISPLAY`
有值、`wl-copy` 可用）上 `wl-copy` 又会成功——两个条件都不满足 → OSC 52 永远不发 →
herdr 拿不到，Mac 剪贴板保持原内容。

早先只在远端 `~/.zshenv` 写 `export PI_CLIPBOARD_OSC52=1` 存在明显盲区：由 `herdr-core`
直接拉起、不经 `zsh` 启动的 `pi` 进程（例如 `hc_subagent` 或直接执行 `pi` 的面板）不会读取
`~/.zshenv`，依然丢失 OSC 52。现在改用上游 `jwu/pi-config` 的进程内方案，在个人仓库
`nantas/pi-config` 中提供全局扩展 `clipboard-osc52.ts`：只要 `process.stdout.isTTY` 为真，
就在 Pi 进程内设置 `PI_CLIPBOARD_OSC52=1`，所有交互式会话（无论由 `zsh`、`herdr-core` 还是
`hc_subagent` 启动）都会稳定发 OSC 52，且不污染非 TTY 管道输出。

跨机器同步分工如下：

- **Linux 检出 `pi-config`**：`run_once_after_50-pi-config.sh.tmpl` 负责检出或快进更新
  `nantas/pi-config`（优先复用 `~/.pi/agent/catalog/pi-config.yaml` 或 `~/projects/pi-config` /
  `~/data/projects/pi-config` 的既有目录），不自动覆盖 `~/.pi/agent/`；实际同步由用户在目标机
  运行 `scripts/sync-pi-agent.sh`（或在 Pi 内调用 `$sync-pi-config`）确认后执行。
- **macOS `keys.json`**：`~/.config/herdr-app/keys.json` 仍是运行时文件（编辑后升级不再自动补
  新默认键），由 `run_onchange_after_17-herdr-keys.sh.tmpl` 在 macOS 上幂等维持 `cmd-c` / `cmd-v`
  统一策略。
- **远端 `herdr-core` 版本**：保持局域网 Linux 端 `herdr-core >= 0.1.22` 以获得跨机大文件/截图
  分片粘贴。可从 Mac 直接触发升级（运行中的终端会保留；daemon 重启瞬间 `hc exec` 会报断线，
  随后用 `hc machine ls` 核对版本与连接状态即可）：

```sh
hc exec --on <machine> -- bash -lc 'hc update --json'
hc machine ls
```

## 验证

```bash
# Herdr app 的配置与窗口
herdr-app status
herdr-app check ~/.config/herdr-app/mods/<name>

# daemon 侧（herdr-core）
hc ls --json
```

配置写错时 `herdr-app` 把错误写进 `settings.error`、`layout.error`、`keys.error`、
`programs.error`（`herdr-app status` 也会列出）。
