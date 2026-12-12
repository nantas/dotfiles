# 自建 Tailscale DERP：部署与运维

本文将一次 ECS 部署整理为可复用流程。原部署使用 systemd、userspace 模式与手动证书。端口、资源限制和 region 编号在下文中均为示例。DERP 是直连失败时的中继，STUN 协助发现路径。优先检查直连和 peer relay。流量经过服务器，带宽、费用和延迟取决于实际线路。现有配置和状态均应先检查，不要覆盖已有服务。

以下操作分别标明本地与 ECS。变量只在各自 shell 中有效，不要提交实际值或命令输出。示例中的 `read -r -p` 是 Bash 语法，macOS 默认 zsh 不支持，请用 `bash` 执行或改用 zsh 的 `read -r "var?提示: "`。若机器上有 herdr，`hc exec --on` 接的是机器别名，与 SSH 目标是两个概念，本手册统一用 SSH。

## 准备与云安全组

本地需要已配置默认身份的 `aliyun` CLI、Go、Git、OpenSSL、SSH 和 SCP。ECS 需要 systemd、对应架构的 Linux 和 sudo。事先确定 tailnet 管理权限、SSH 主机身份、目标架构、可用内存和公网 IPv4。选定的源码 revision 应支持下文参数和 `sha256-raw` 固定证书。

本地交互式填入私下选定的值。复用 CLI 已有默认鉴权，不读取或改写鉴权文件。

```bash
read -r -p '地域: ' REGION
read -r -p '实例 ID: ' INSTANCE_ID
aliyun sts GetCallerIdentity >/dev/null
aliyun ecs DescribeInstances --RegionId "$REGION" --InstanceIds "[\"$INSTANCE_ID\"]"
```

确认返回的是目标实例，私下记录公网 IPv4 和全部关联安全组。还应检查 ECS 本机防火墙和已有监听端口。

先只读查询现有规则，确认要开的端口缺失、且安全组没有被其他实例共用或承载无关业务。以下示例开放 TCP 33445 与 UDP 3478，来源范围按实际客户端需求收窄。

```bash
read -r -p '安全组 ID: ' SECURITY_GROUP_ID
aliyun ecs DescribeSecurityGroupAttribute --RegionId "$REGION" --SecurityGroupId "$SECURITY_GROUP_ID"
```

返回中 `IpProtocol` 为大写（`TCP`/`UDP`），`Policy` 为 `Accept` 的行即放行规则。确认规则缺失且授权不影响其他业务后，逐条执行写操作，每次只放一条。授权命令只返回 `RequestId`，新增规则的 `SecurityGroupRuleId` 要在授权后重新执行只读查询，对照前后差异记下来，供撤回使用。

```bash
read -r -p '允许的来源 CIDR: ' SOURCE_CIDR
aliyun ecs AuthorizeSecurityGroup --RegionId "$REGION" --SecurityGroupId "$SECURITY_GROUP_ID" \
  --Permissions.1.IpProtocol tcp --Permissions.1.PortRange 33445/33445 --Permissions.1.SourceCidrIp "$SOURCE_CIDR"
aliyun ecs AuthorizeSecurityGroup --RegionId "$REGION" --SecurityGroupId "$SECURITY_GROUP_ID" \
  --Permissions.1.IpProtocol udp --Permissions.1.PortRange 3478/3478 --Permissions.1.SourceCidrIp "$SOURCE_CIDR"
```

每条授权后重新执行上面的只读查询确认。勿修改已有规则。参数以 `aliyun ecs AuthorizeSecurityGroup --help` 输出为准。

## 构建与上传

本地进入已有 Tailscale 源码工作树，确认选定的 revision、工作树干净、Go 版本满足该 revision 要求。不要在未知状态切换或覆盖源码。以下为 Linux amd64 示例，其他架构需相应修改 `GOARCH`。三个二进制必须来自同一 revision。保存 revision 与哈希供升级回滚。构建产物放入独占的临时目录，避免与 `/tmp` 里其他进程的固定文件名冲突。

```bash
git status --short
git rev-parse HEAD
BUILD_DIR=$(mktemp -d)
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o "$BUILD_DIR/derper" ./cmd/derper
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o "$BUILD_DIR/tailscaled" ./cmd/tailscaled
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o "$BUILD_DIR/tailscale" ./cmd/tailscale
shasum -a 256 "$BUILD_DIR"/derper "$BUILD_DIR"/tailscaled "$BUILD_DIR"/tailscale
read -r -p 'SSH 目标: ' ECS
RECV_DIR=$(ssh "$ECS" 'mktemp -d') && test -n "$RECV_DIR" && scp "$BUILD_DIR/derper" "$BUILD_DIR/tailscaled" "$BUILD_DIR/tailscale" "$ECS:$RECV_DIR/" && printf '%s\n' "$RECV_DIR"
```

ECS 侧用独占临时目录接收，避免与 `/tmp` 固定文件名冲突。以上命令用 `&&` 串接，任一步失败即终止，不会误传到根路径。若改用 Herdr 私有通道传输，机器别名在本机 Herdr 配置里查看，传输时注意 `hc exec` 直接传 argv、不经 shell，stdin 重定向需以显式 shell 封装。

ECS 上接入上传目录，与本地输出核对哈希，三者一致才继续。首次部署前先检查机器现状。若已运行 Tailscale 或其他服务，先制定共存方案，不要直接替换。以下首次安装命令只适用于目标路径空闲的机器。

```bash
read -r -p '上传目录: ' RECV_DIR
sha256sum "$RECV_DIR"/derper "$RECV_DIR"/tailscaled "$RECV_DIR"/tailscale
systemctl status tailscaled derper --no-pager
ss -tulpn
free -h
df -h
```

首次安装在 ECS 上执行以下命令。

```bash
sudo install -m 755 "$RECV_DIR/derper" "$RECV_DIR/tailscaled" "$RECV_DIR/tailscale" /usr/local/bin/
sudo install -d -m 700 /var/lib/tailscale /var/lib/derper /var/lib/derper/certs
```

## 证书与服务

只在首次部署且证书目录为空时生成证书。ECS 上将 `PUBLIC_IP` 设为经云控制面确认的公网 IPv4。`derper` 在 `-certmode manual` 且 `-hostname` 为 IP 字面量时，首次启动会在证书目录（需预建且全新，无已有证书文件）自动生成匹配该 IP 的自签证书，文件名与 `-hostname` 一致（`<IP>.crt` 与 `<IP>.key`）。无需手工 `openssl req` 造证书。旧节点若缺证书文件，先从备份恢复，不要重新生成。重建证书会改变指纹。证书私钥与节点状态备份都须保密。

```bash
read -r -p '公网 IPv4: ' PUBLIC_IP
sudo ls -la /var/lib/derper/certs
```

目录确认为空后，创建以下两个单元。tailscaled 的 userspace 模式不创建 TUN 设备，不改路由。socket 仅供本机 derper 鉴权。已有同名单元时不要覆盖。

`/etc/systemd/system/tailscaled.service` 内容如下。

```ini
[Unit]
Description=Tailscale userspace daemon
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/tailscaled --tun=userspace-networking --state=/var/lib/tailscale/tailscaled.state --socket=/var/run/tailscale/tailscaled.sock
RuntimeDirectory=tailscale
RuntimeDirectoryMode=0755
StateDirectory=tailscale
StateDirectoryMode=0700
Restart=always
MemoryMax=192M

[Install]
WantedBy=multi-user.target
```

`/etc/systemd/system/derper.service`，把 `PUBLIC_IP` 替换为同一公网 IPv4（systemd 单元不展开 shell 变量）。监听通配地址适用于云端 1:1 NAT，需先确认端口空闲。`-http-port -1` 关闭额外 HTTP 监听，不占用 80。manual 模式在示例高端口提供 TLS，不需要域名或 443。`-verify-clients` 依赖同一 tailnet 的本机 tailscaled 和默认 socket。`-c` 指定的是 derper 的节点状态文件。

```ini
[Unit]
Description=Tailscale DERP server
After=network-online.target tailscaled.service
Wants=network-online.target
Requires=tailscaled.service

[Service]
ExecStart=/usr/local/bin/derper -a :33445 -http-port -1 -stun -stun-port 3478 -certmode manual -certdir /var/lib/derper/certs -c /var/lib/derper/derper.conf -hostname PUBLIC_IP -verify-clients
Restart=always
MemoryMax=128M

[Install]
WantedBy=multi-user.target
```

`MemoryMax` 只是示例。过低可能触发 OOM，按实际内存余量调整。

ECS 上启动并交互入网，按输出的登录地址在浏览器完成授权，勿公开地址或身份信息。

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now tailscaled
sudo /usr/local/bin/tailscale --socket=/var/run/tailscale/tailscaled.sock up
sudo /usr/local/bin/tailscale --socket=/var/run/tailscale/tailscaled.sock status
sudo systemctl enable --now derper
```

在管理控制台确认该节点已授权，并按组织策略管理密钥过期。需要长期无人值守时可在控制台对该节点关闭密钥过期，或提前安排续期。不得把认证密钥写入单元。确认 `derper` 日志无 socket 或鉴权错误。

证书已由 derper 首启生成，从 ECS 本机日志或磁盘文件提取指纹。日志方式查 derper 启动日志中的 `CertName: "sha256-raw:<hex>"` 一行。文件方式在可信 SSH 会话里执行以下命令，输出冒号分隔的指纹后手工去冒号并转小写。

```bash
sudo openssl x509 -in "/var/lib/derper/certs/$PUBLIC_IP.crt" -noout -fingerprint -sha256
```

取 64 位十六进制小写摘要，加前缀 `sha256-raw:`，通过可信渠道填入下方 `CertName`。不可把未经认证的远程连接返回的证书当作信任来源。记录证书到期时间。轮换时必须同步更新控制面指纹，旧客户端更新前可能无法连接。

## 合并控制面配置

先备份现有 Access Controls 策略。在管理控制台将以下 `derpMap` 属性合并进已有策略，保留其他 ACL、grant 和其他 region，不要整份覆盖。`900` 是示例，先确认没有冲突。替换地址、指纹和名称，节点 `RegionID` 必须一致。`OmitDefaultRegions: false` 保留官方默认区。

```json
{
  "derpMap": {
    "OmitDefaultRegions": false,
    "Regions": {
      "900": {
        "RegionID": 900,
        "RegionCode": "example",
        "RegionName": "Example DERP",
        "Nodes": [
          {
            "Name": "900a",
            "RegionID": 900,
            "HostName": "PUBLIC_IP",
            "IPv4": "PUBLIC_IP",
            "DERPPort": 33445,
            "STUNPort": 3478,
            "CertName": "sha256-raw:REPLACE_WITH_CERTIFICATE_SHA256"
          }
        ]
      }
    }
  }
}
```

保存前用控制台校验，保存后从客户端检查配置是否下发。客户端版本必须支持该指纹格式。

## 验收与诊断

ECS 上检查单元、监听、近期日志、userspace 未创建 TUN、以及同机容器。若机器已有其他 Tailscale 实例，不能单凭网卡存在判定此实例失败。容器重启后（例如 ECS 重启）也要复查这一节。

```bash
systemctl is-active tailscaled derper
sudo ss -tulpn
sudo journalctl -u tailscaled -u derper -n 50 --no-pager
ip link show tailscale0
free -h
sudo /usr/local/bin/tailscale --socket=/var/run/tailscale/tailscaled.sock status --json
sudo /usr/local/bin/tailscale --socket=/var/run/tailscale/tailscaled.sock status
```

同机有 Docker 时再执行 `docker ps --format 'table {{.Names}}\t{{.Status}}'` 复查容器，重启后（例如 ECS 重启）也要复查这一节。

客户端上检查自定义 region 已下发、STUN 可用、连接路径与实际延迟。

```bash
tailscale debug derp-map
tailscale netcheck
tailscale status
tailscale status --json
```

`tailscale status --json` 的预期形态。`BackendState` 为 `Running`，userspace 模式对应 `TUN` 为 `false`。节点密钥过期字段是 `Self.KeyExpiry`，为空表示已关闭密钥过期，有值则记录到期时间并安排续期。`Self.Relay` 命中自定义 region 时等于该 region 的 `RegionCode`（示例即 `example`），选中其他默认区也可能正常。

`netcheck` 的最近 region 会随网络变化，未选中不等于故障。`status` 的直连、peer relay 与 DERP 是不同路径。实际测试客户端连接和业务访问，并检查 ECS 日志。客户端可用以下命令从外部比对服务端证书指纹，与控制面 `CertName` 应一致，输出同样去冒号并转小写。

```bash
read -r -p '服务地址 host:port: ' ADDR
openssl s_client -connect "$ADDR" </dev/null 2>/dev/null | openssl x509 -noout -fingerprint -sha256
```

`tailscale debug derp 900` 使用临时身份时可能被 `-verify-clients` 拒绝，不能据此判断已授权节点不可用。IPv6 不可用或关闭 HTTP 探测的警告也须结合实际网络判断。

TLS 失败时，在可信 SSH 会话重新计算磁盘证书摘要，与控制面固定值比较，再从客户端检查服务端证书是否一致。远端证书本身不是信任锚。拒绝连接时检查入网、密钥过期、socket 和日志。UDP 不通时检查安全组、本机防火墙与监听。延迟升高时检查客户端路由、出口及服务器带宽，以及是否被代理绕行到海外出口。公网探测与日志可能含敏感信息，不要公开。

## 维护、升级与撤除

定期检查证书有效期、节点密钥、日志、内存、磁盘、带宽与同机服务健康。DERP 中继大文件会占用服务器出网，可能影响其他服务。

备份 `/var/lib/derper/`（含证书与节点状态）、`/var/lib/tailscale/`、两个 systemd 单元、控制面策略和对应 revision 的三个二进制。状态与私钥使用加密、受限访问的备份，验证可恢复。丢失 tailscaled 状态会改变节点身份并需重新授权。丢失证书会改变指纹。丢失 derper 节点状态同样会改变其身份。

小内存机器可选新增 swap。1 GiB 文件 swap 加 `vm.swappiness=10` 是常见示例配置。配置涉及 fstab 与 sysctl 追加，有覆盖既有配置的风险，建议逐项手工核对后执行，不提供一键命令。新增前先用 `free -h`、`swapon --show` 和磁盘余量确认现状。

升级前先在本地按前述流程用同一新 revision 构建、上传并核对全部哈希，确认无误才进入维护窗口。升级窗口内先完成三份旧二进制备份与状态备份，再开始替换。`.old` 备份如已存在先归档再覆盖。替换使用同文件系统的原子改名，避免半写状态。确认没有其他业务依赖同名服务后执行。顺序是先停 derper、再停 tailscaled，换完先起 tailscaled 并确认状态正常，确认入网后再单独起 derper，最后按验收一节检查。以下子 shell 用 `set -e` 保证失败即停。

```bash
( set -e
  for f in derper tailscaled tailscale; do
    sudo test -e "/usr/local/bin/$f.old" && sudo mv "/usr/local/bin/$f.old" "/usr/local/bin/$f.old.$(date +%s)"
    sudo cp -a "/usr/local/bin/$f" "/usr/local/bin/$f.old"
  done
  sudo systemctl stop derper tailscaled
  for f in derper tailscaled tailscale; do
    sudo install -m 755 "$RECV_DIR/$f" "/usr/local/bin/$f.new"
    sudo mv "/usr/local/bin/$f.new" "/usr/local/bin/$f"
  done
  sudo systemctl start tailscaled
  sudo systemctl is-active tailscaled
  sudo /usr/local/bin/tailscale --socket=/var/run/tailscale/tailscaled.sock status
)
```

以上全部通过后，单独启动 derper。

```bash
sudo systemctl start derper
```

启动后按验收一节逐项复查。失败时停止两个服务，从 `.old` 备份恢复同一旧 revision 的二进制，再依次启动并验收。不要混用版本。不要未经评估就覆盖更新期间产生的状态。`.old` 备份确认稳定后清理。

撤除按以下顺序，先软后硬。先从控制面仅移除本节点或本次添加的 region，保留其余策略。确认无其他依赖后停用这两个专用单元。撤除前确保已切回可用中继区域，避免断网。ECS 上执行以下命令。

```bash
sudo systemctl disable --now derper tailscaled
```

然后回到本地，复用此前记下的 `REGION` 与 `SECURITY_GROUP_ID`，逐条撤回本次新增且确认不再被其他业务使用的规则。

```bash
read -r -p '待撤回的安全组规则 ID: ' RULE_ID
aliyun ecs RevokeSecurityGroup --RegionId "$REGION" --SecurityGroupId "$SECURITY_GROUP_ID" --SecurityGroupRuleId.1 "$RULE_ID"
```

保留受保护备份，确认恢复需求后再处理状态、证书和二进制。
