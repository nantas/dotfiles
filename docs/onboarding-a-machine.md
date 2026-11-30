# 在另一台机器上接入 dotfiles

> **读者：运行在 macOS 或 Windows 机器上的 coding agent。**
> 这份文档是自包含的。你不需要看到过铺设这个仓库的那次会话，但你需要能读
> `docs/design.md`（那里有完整的设计推导），以及能在这个仓库里执行 git 与 shell 命令。
>
> 写这份文档的机器是 **Linux（Arch）**，那里的迁移已经**完成并验证**：67 个文件由 chezmoi
> 管理，`chezmoi diff --include=files` 为 0，二次 apply 输出 0 行。**把那台机器当作参考实现**，
> 当本文与现状冲突时，以 `docs/design.md` 和实际的源文件为准。
>
> **macOS 使用个人源 `nantas/dotfiles`**，由 chezmoi 管理 Ghostty、Herdr、git、zsh、
> Worktrunk 与 gh 的配置。工具安装和跨机配置同步分别见 §3 和 §4。
>
> **Windows 侧已接入完成**（Windows 11 10.0.26200）：`.chezmoiignore` 加了反向排除、补了
> yazi / gitui / glow / zed 的 AppData 目标、把 clink 接线写回内容、修了 git credential helper，
> 并给 6 个 `run_*.sh` 加了「Windows 渲染为空」的外层短路。`chezmoi apply` 跑通并验证：退出码 0、
> 第二次 0 行、`diff --include=files` 为 0、脚本条目为 0。真正的结论记在 §5 与 `docs/design.md`
> 的「Windows 接入」一节。

---

## 0. 先读这三件事

1. **[`docs/design.md`](design.md)** —— 仓库的完整设计。至少读「仓库边界」「源布局与来源映射」「模板化的文件」
   「属性前缀会进源路径」「脚本层：`run_` 前缀」几节。
2. **本文第 2 节的铁律** —— 违反它会造成不可逆的数据丢失。
3. **你所在平台的现状** —— 那台机器上的 home 目录配置，很可能和你将要 apply 的源**不一致**。

---

## 1. 背景（30 秒）

上游 `jwu/dotfiles` 接替了 `jwu/configs`、`jwu/desktop-settings` 和 `jwu/install-arch`。
macOS 现从个人仓库 `nantas/dotfiles` 读取 chezmoi 源。

职责被切成三层：

| 层 | 手段 | 需要 root |
| --- | --- | --- |
| 配置同步 | `chezmoi apply`，目标按平台筛选 | 否 |
| 工具安装 | macOS 用个人源的 Brewfile 和同步脚本，其他平台用 `bootstrap/` 入口 | 视平台而定 |
| 运行时动作 | `run_*` 脚本按前缀决定执行时机 | 否 |

已有机器上的配置可能比源更新，首次接入前先逐项比对。

---

## 2. 铁律：比对之前不要 `apply`

```bash
# 错的顺序（会覆盖机器上更新的配置）
chezmoi init --apply

# 对的顺序
chezmoi init
chezmoi diff --include=files      # 先看会改什么
```

原因：`apply` 是「让 home 目录匹配源」。如果源里的那一份比你 home 目录旧，apply 就会用旧内容**覆盖**
你机器上更新的配置。Linux 那边已经证实过这种漂移真实存在——`~/.config/git/config` 比仓库版本
多出 `gh auth login` 写入的 credential 段。

**每一条 diff 都要判断方向，不能默认「源是对的」。**

---

## 3. 步骤

> Linux 和 Windows 的装机入口是 `bootstrap/arch.sh`、`bootstrap/debian.sh` 和
> `bootstrap/windows.bat`。已有配置的机器先按 §3.4 比对。
>
> macOS 先装 Homebrew，再按 §3.1–3.3 接入个人源。工具清单在 `bootstrap/macos.Brewfile`。
> 在检出目录运行 `bash scripts/sync-macos-tools.sh --dry-run` 查看工具同步计划，去掉 `--dry-run`
> 执行同步。配置差异用 §3.4 的命令核对。
>
> Debian 服务器（无 GUI）多一层主机开关，见 [`ecs.md`](ecs.md)：`[data] headless = true`
> 会让桌面目标不进 home 目录，三台 GUI 机器不受影响。

### 3.1 安装 chezmoi

**macOS**

```bash
brew install chezmoi
```

**Windows**（PowerShell，任选其一）

```powershell
winget install twpayne.chezmoi
# 或： scoop install chezmoi
```

### 3.2 检出源仓库

```bash
# macOS
mkdir -p ~/bin
git clone git@github.com:nantas/dotfiles.git ~/bin/dotfiles

# Windows（%USERPROFILE%\bin\dotfiles，与原来的 configs 布局一致）
git clone git@github.com:jwu/dotfiles.git "$env:USERPROFILE\bin\dotfiles"
```

### 3.3 写 `sourceDir`

源不在 chezmoi 的默认位置（`~/.local/share/chezmoi`），所以要显式告诉它。**这是必须的**，
Linux 那边第一次不带 `--source` 跑 `chezmoi apply` 就报过
`stat /home/jwu/.local/share/chezmoi: no such file or directory`。

**macOS** — `~/.config/chezmoi/chezmoi.toml`：

```toml
sourceDir = "/Users/<你的用户名>/projects/dotfiles"
```

Worktrunk 需要自定义工作树根目录时，在同一文件的 `[data]` 下设置 `worktrunk_root`。
macOS Shell 凭据与私有环境变量放在 `~/.zshenv.local`，由 `.zshenv` 加载。细节见
[chezmoi-notes.md](chezmoi-notes.md#macos-的本机覆盖)；如果本机已有含敏感变量的 `~/.zshenv`，
在 `apply` 前先按下面 3.4.1 拆分迁移。

**Windows** — `%USERPROFILE%\.config\chezmoi\chezmoi.toml`（用正斜杠或转义反斜杠）：

```toml
sourceDir = "C:/Users/<你的用户名>/bin/dotfiles"
```

验证：`chezmoi source-path` 应输出你刚写的路径。

### 3.4 比对（这一步是本次任务的核心）

```bash
chezmoi diff --include=files
chezmoi managed --include=files      # 源认为它管着哪些文件
```

对**每一个**有差异的文件，判断方向：

| 情况 | 判据 | 处理 |
| --- | --- | --- |
| home 目录版本更新 | home 目录的 mtime 更晚，或内容里含本机特有的东西（路径、凭据、hostname） | **`chezmoi add <文件>`** 收进源，把 home 目录版本变成真源 |
| 源版本更新 | 源里的内容确实是你想要的、home 目录那份是旧的残留 | 保留源版本，稍后 `apply` 覆盖 |
| 只在 home 目录存在 | `chezmoi managed` 里没有，但文件确实是你维护的配置 | `chezmoi add` 纳入（注意先读 §4 的排除清单） |
| 只在源里存在 | 受管文件在 home 目录不存在 | 核对文件属于本机，再决定是否部署 |

**把你判断出的漂移清单连同证据（mtime、diff 摘要）报告给用户**，`chezmoi add` 之前请用户确认。
不要自己替用户决定哪一份是他想要的。

#### 3.4.1 macOS 既有 `~/.zshenv` 敏感配置拆分（`apply` 前必做）

如果这台 Mac 的 `~/.zshenv` 里已经写有明文 token、API key、私有代理绕过规则或机器特有路径，
直接 `chezmoi apply` 会用公开仓库里的 `dot_zshenv.tmpl` 覆盖它。必须先做拆分：

1. **以 `0600` 权限备份原文件**，避免迁移失误丢凭据：

   ```bash
   cp -p ~/.zshenv ~/.zshenv.pre-chezmoi.bak
   chmod 600 ~/.zshenv.pre-chezmoi.bak
   ```

2. **对照渲染后的公共模板**：

   ```bash
   chezmoi execute-template < "$(chezmoi source-path)/dot_zshenv.tmpl"
   ```

   核对哪些公开 PATH / 工具环境已经由模板覆盖，哪些属于敏感或本机私有项。
   注意不要把含明文凭据的 diff 内容贴进公开仓库、文档或共享日志。

3. **抽离敏感与私有项到 `~/.zshenv.local`**：
   将所有明文 API key / token / 密码、私有内网 `NO_PROXY` / 代理规则、本地凭据脚本加载以及
   不适合入仓的机器特有变量写入 `~/.zshenv.local`（`dot_zshenv.tmpl` 末尾会自动加载该文件），
   收紧权限并校验语法：

   ```bash
   chmod 600 ~/.zshenv.local
   zsh -fn ~/.zshenv.local
   ```

4. **执行 `chezmoi apply`**：若旧 `~/.zshenv` 含明文凭据，本次执行建议省略 `-v`，避免把删除行
   中的旧明文打印到终端输出。

5. **验证变量生效后清理备份**（只检查非空，不打印值）：

   ```bash
   zsh -c '[ -n "${<YOUR_SECRET_VAR>:-}" ] && echo loaded || echo missing'
   ```

   新开终端确认无异常后，再删除 `~/.zshenv.pre-chezmoi.bak`。

### 3.5 补齐平台缺口（见 §5）

Windows 接入时的缺口与做法见 §5。macOS 的配置范围和工具同步见 §1、§3 与设计记录。

### 3.6 apply 与验证

```bash
chezmoi apply -v
```

- macOS 的 chezmoi 配置部署无需 sudo。
- 若某个 `run_*` 失败，**不要**简单重跑：chezmoi 会把**失败的**脚本也记进 `scriptState`，
  失败的脚本不会自动重试。修好之后要先清记账：

  ```bash
  chezmoi state delete-bucket --bucket=scriptState
  chezmoi apply -v
  ```

验证：

```bash
chezmoi diff --include=files        # 应为 0
chezmoi status                      # 核对受管文件状态，检查待执行脚本
```

### 3.7 把改动回写到仓库

你在比对时可能 `chezmoi add` 了新文件、修了脚本。这些改动**属于仓库**，要提交：

```bash
cd ~/bin/dotfiles
git pull --ff-only          # 先拉，避免和 Linux 机器的改动打架
git add -A
git commit -m "<平台>: <做了什么>"
git push
```

**提交信息用英文**，风格参考 `git log`：短句、说明「为什么」而不是「改了什么」。

如果 `git pull` 出现冲突：**停下来报告用户**，不要自作主张地解决——两边都可能是对的。
`git push` 若报 SSL 错误，见 §6。

---

## 4. 不要纳管的东西

`docs/design.md` 里「pi 的可变状态」「fcitx5 的运行时边界」两节有完整清单。摘要：

| 类型 | 例子 | 原因 |
| --- | --- | --- |
| 凭据 | `~/.pi/agent/auth.json` | 密钥 |
| 运行时产物 | `~/.local/share/fcitx5/rime/`（156 MB，含词库、`build/`、用户词频） | 不是配置 |
| 缓存与历史 | `sessions/`、`*-cache.json`、`install/`、`npm/` | 不是配置 |
| 本机 UI 状态 | `totalcmd/wincmd.ini`（`AppData/Roaming/GHISLER/create_wincmd.ini` 只在目标缺失时写一份脱敏基线） | 含窗口布局与安装路径，而且 Total Commander 会持续回写它 |
| git 个人层 | `~/.gitconfig` 及其 `includeIf` 引用的 `~/.gitconfig-<身份>` | 含邮箱、人名与 `~/dev/<雇主>/` 这样的工作目录结构。仓库只管公共层 `~/.config/git/config`（`[init]`/`[core]`/`[delta]`/`[i18n]`/`[credential]`），个人层手工维护 |

另外：**`~/.config/chezmoi/chezmoi.toml` 由本机维护**。macOS 的 `~/.config/gh/config.yml` 由 chezmoi 管理，
`~/.config/gh/hosts.yml` 与 `~/.zshenv.local` 留在本机。Codex 和 Magpie 的跨机恢复走 Magpie S3。

Pi 的 `settings.json`、MCP 配置与扩展设置由各机器自行维护。见 [design.md](design.md#pi-的可变状态)。

---

## 5. Windows 接入记录

**(a) `win/nu/*.nu` 没有纳入。** 它没有任何脚本部署，内含旧机器的真实路径
（`e:\Alacritty\settings\`、`E:\Alacritty\vendor\starship.exe`），且用的是 nushell 旧语法
`let-env`。后来 `win/` 整个目录被删除，所以这件事已经不存在了。

**(b) `run_*.sh` 在 Windows 上必然失败，已用「渲染为空」修掉。** chezmoi 把脚本写到临时文件后
直接 `exec(3)`，Windows 报 `%1 is not a valid Win32 application`——shebang 不被使用，
`.chezmoiignore` 也拦不住脚本（脚本没有目标路径）。所以 `20`/`30` 里那种「非 Linux 就 `exit 0`」
在 Windows 上**根本执行不到**。现在的做法是 6 个脚本全部带 `.tmpl`，最外层
`{{ if ne .chezmoi.os "windows" -}} ... {{ end -}}`，Windows 上渲染为空字符串。
**新增 `run_*` 脚本时记得同一套外壳**，否则 `chezmoi apply` 会立刻中止。

需要**只在 Windows 上做**的动作则反过来写：`run_*.ps1.tmpl` 加最外层
`{{ if eq .chezmoi.os "windows" -}} ... {{ end -}}`。chezmoi 按脚本扩展名查自己的
interpreters 表，`.ps1` 会用 PATH 上的 `pwsh`，没有就回退到系统自带的
`powershell.exe 5.1`——所以这条路不需要 bash。`run_onchange_after_16-herdr-mods.ps1.tmpl`
是第一个例子。注意解释器按**渲染后的目标名**选，`.ps1.tmpl` 去掉 `.tmpl` 后仍是 `.ps1`。

**(c) Windows 的 shell 层已不再有手写脚本。** 入口是 `bootstrap/windows.bat`：装 chezmoi
（winget→scoop）→ clone → scoop 装工具与 per-user Nerd Font → 写三个用户环境变量 →
`chezmoi init --apply`。**不需要管理员**。codepage 与别名在
`AppData/Local/clink/session.lua`，终端起 `cmd /s /k %LOCALAPPDATA%\clink\session.cmd` 来注入
Clink；这里**不能**改用 `clink autorun`：Clink 的 `os.setenv` 改不了 cmd 自身的环境块，starship
拿不到 `STARSHIP_CONFIG` 就退回内置默认值，所以变量必须在 cmd 用 `/k` 执行的脚本里 `set`。
`win/` 整个目录已删除；推导见
[`windows-shell.md`](windows-shell.md)。**新增 `bootstrap/*.bat` 记得必须 CRLF**
（`.gitattributes` 已用 `-text` 固定）。

**(d) pi 的接线由 chezmoi 与 `bootstrap/windows.bat` 一起补。** `create_settings.json.tmpl` 渲染
出的 `extensions` 在 Windows 上是 `c:/bin/pi-config/extensions`（pi 会展开 `~`，所以 Unix 那份
写 `~/bin/pi-config/extensions` 就够）。clone 由 `bootstrap/windows.bat` 的 `:ENSURE_PI_CONFIG`
步骤负责，目标是固定的 `C:\bin\pi-config`；**node 现在由同一份 bootstrap 的 scoop 步骤装上**
（`nodejs-lts`），pi CLI 仍是手工装（`npm i -g @earendil-works/pi-coding-agent`），因为
`run_once_after_50` 在 Windows 上渲染为空。见 [`dev-env.md`](dev-env.md)。

`run_once_after_50-pi-config.sh.tmpl` 在 Windows 上渲染为空，所以 Windows 那条路径上的 clone
完全靠 bootstrap。这台机器以前是手工 clone 到 `C:\dev\pi-config` 再让 `settings.json` 指向它，
现在统一成 `C:\bin\pi-config`，新机器按 bootstrap 走即可，不必再补手工接线。

---

## 6. 网络

有的 Linux 机器直连 GitHub HTTPS 会失败（`OpenSSL SSL_read: unexpected eof while reading`）。
`~/.gitconfig` 的 `[http]` 段和 `~/.ssh/config` 的 `ProxyCommand` 都是个人层，不进仓库，也不要把查到的值抄回本文。先在本机看：

```sh
git config --global --get-regexp 'proxy'
rg -n 'ProxyCommand|7890' ~/.ssh/config
```

`git push` 若报 SSL 或超时，先判断是网络环境问题还是本机代理没开。需要时用一次性 `git -c http.proxy=...`，指向本机 mihomo 的混合端口（仓库里的浏览器 flags 与 `pon` 用 `127.0.0.1:7890`），不要为了整齐写进仓库。服务是否在听、当前节点是什么，见 [`mihomo.md`](mihomo.md)。

浏览器侧是另一个口径：`~/.config/{chrome,chromium}-flags.conf` 里的
`--proxy-server=http://127.0.0.1:7890` **由 dotfiles 管着，每台 Linux 机器都会拿到**。
它来自本机的 mihomo。如果你的机器没在 7890 上跑代理，把那份文件里的 `--proxy-server` 与
`--proxy-bypass-list` 两行删掉就行——`--proxy-bypass-list` 只放行内网，留着会让浏览器整体
断网。取舍与理由见 `docs/design.md` 的「浏览器代理」一节。

---

## 7. 回报格式

完成（或卡住）后，按下面结构回报，这样在 Linux 机器上能直接核对：

```markdown
## 平台
macOS 15.x / Windows 11（写明版本）

## 执行到哪一步
3.1 … 3.7 中的哪一步完成/卡住

## 比对结果
| 文件 | 方向 | 依据（mtime / 内容摘要） | 处理 |
| --- | --- | --- | --- |
| ~/.zshrc | home 目录更新 | home 目录 09-27，源 09-25 | chezmoi add |
| …      |            |                        |          |

## 我改动的仓库内容
<列出新增/修改的源文件；给出 commit hash>

## 验证
- chezmoi diff --include=files: <数字>
- chezmoi status 的剩余文件差异: <清单>
- 失败的 run_* 脚本（如有）: <名字 + 原因>

## 未解决 / 需要用户决定
<例如：某处漂移不确定哪份是对的>
```

**最后**：回到 Linux 机器时，那边的 agent 会做三件事——`git pull` 看你推的改动、
核对源文件是否仍然自洽（Linux 上 `chezmoi diff --include=files` 必须回到 0）、
以及检查你新加的短路是否破坏了 Linux 分支（20/30 脚本在 Linux 上仍应正常构建）。

---

## 8. 一句话总结

**先 `diff` 比对，再 `apply`；判断方向，不要默认源是对的；需要 root 的动作用 bootstrap；
`run_*` 脚本失败后要清 `scriptState` 才能重试；改完推回仓库。**

macOS 接入后，通过 Magpie S3 恢复已有的 Magpie 与 Codex 配置。上游平台首次无密初始化与
鉴权流程见 [magpie.md](magpie.md)。
