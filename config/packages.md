# 单元3：必装包清单 — CMIOT AX18 (IPQ6018)

> 硬件：IPQ6018 四核 A53 / 1GB RAM（改）/ rootfs 分区 96.5MB / 64GB USB3 extroot（8G overlay + 1G swap + 48G data）
> 场景：OpenClash + mihomo（Fake-IP）、武汉电信宽带、LibWrt/OpenWrt 25.12 系（kernel 6.12、apk、firewall4/nftables）
> 配套片段：`packages.config`（同目录，追加到 `.config` 后 `make defconfig`）
> 体积均为 arm64 **估算值**（squashfs 压缩后增量），非实测；编译后以 `bin/` 实际镜像大小为准。

## 0. 总原则（先看这条，再看清单）

1. **kmod 一律 `=y` 内置，绝不 `=m` 后装。** 内核模块与内核版本 hash 锁定，云编译换内核后旧 kmod 全部失效——这正是上次 LibWrt 缺 `kmod-tun`/`kmod-inet-diag`、apk 拒绝装、只能手动解 ipk 的根源。凡是 TUN、tproxy、USB、文件系统、WireGuard 的 kmod，全部编进镜像。
2. **extroot 依赖链必须 `=y`。** USB 存储 + ext4 + block-mount 若不在镜像里，USB 盘挂不上 overlay，extroot 直接失效，且无网时无法补装。
3. **大而可选的 `=m`，装到 extroot。** Tailscale 这类 Go 大二进制不进 squashfs，只编成 apk 包，刷机后装进 USB overlay；USB 坏了丢它不影响路由本体。
4. **rootfs 96.5MB 是硬顶，目标镜像 ≤70MB。** 留 ≥25MB 给内置 overlay 做 USB 失效时的兜底（能开机、能上网、能 SSH 救砖），不要把分区塞满。
5. **mihomo 内核 + geo 数据不进镜像。** OpenClash 首次启动下载的 core（arm64 约 30–45MB）+ geoip/geosite（约 10–20MB）必须落在 extroot overlay 的 `/etc/openclash/`，这是 extroot 存在的首要理由。
6. **只走 nftables（fw4）一条路。** 不装 iptables 那套（`iptables`、`iptables-mod-tproxy/extra`、`ipset`、`ip6tables-mod-nat`），与 fw4 混装是 OpenClash 透明代理失效的经典坑。

## 1. OpenClash 依赖（web 核实，2027-01-01）

来源：vernesong/OpenClash 官方 README 依赖表 + `luci-app-openclash/Makefile`（v0.48.002）。

- Makefile 硬依赖（`DEPENDS`）：`dnsmasq-full bash curl ca-bundle ip-full ruby ruby-yaml kmod-tun unzip`
- README nftables/fw4 路线另需：`kmod-nft-tproxy kmod-inet-diag luci-compat luci luci-base`
- README 可选：`kmod-tun`（TUN 模式，Makefile 已硬依赖）、`kmod-inet-diag`（PROCESS-NAME 规则）、IPv6 NAT（iptables 路线才用 `ip6tables-mod-nat`，fw4 路线用 `kmod-nft-nat6`）

| 符号 | 作用 | 备注 |
|---|---|---|
| `luci-app-openclash` | 插件本体 | **非官方 feed**，需 ImmortalWrt feed 或手动加 vernesong 仓库；feed 没加时 defconfig 会静默丢弃该符号（见 §9 验证） |
| `dnsmasq-full` | DNS 劫持 / Fake-IP / nftset 分流 | 必须替换默认 `dnsmasq`（二者冲突）；子选项开 `nftset`，**不开 `ipset`**（fw4 用 nftset） |
| `bash` | OpenClash 脚本 shebang | BusyBox ash 不兼容其脚本 |
| `curl` + `ca-bundle` | 订阅更新、core 下载、HTTPS 校验 | 只装 `ca-bundle`，不再叠 `ca-certificates`（重复） |
| `ip-full` | 策略路由 / fwmark / TUN 路由表 | 替换默认 `ip-tiny` |
| `ruby` + `ruby-yaml` | YAML 配置解析/改写（yml_change） | 体积大头，见 §8；不可省 |
| `unzip` | 解压 core / geo 包 | |
| `luci-compat` | 旧式 Lua CBI 兼容层 | OpenClash 界面依赖 |
| `coreutils-nohup` | 后台守护 core | 旧版依赖表有、现 Makefile 无；体积小，保留防脚本调用失败 |
| `kmod-tun` | TUN 模式虚拟网卡 | **上次事故缺的包之一，必须 =y** |
| `kmod-inet-diag` | PROCESS-NAME 规则 / socket 诊断 | **上次事故缺的包之二，必须 =y**；不用 PROCESS-NAME 也留着，mihomo 诊断要用 |
| `kmod-nft-tproxy` | fw4 下 TPROXY 透明代理（UDP/TCP） | Fake-IP + TUN 混合模式也需要 |
| `kmod-nft-socket` | nft socket 匹配（绕过本机流量等） | OpenClash 未明列，体积小，补上防规则下发失败 |
| `kmod-nft-nat6` | IPv6 NAT / v6 透明代理 | 武汉电信有 IPv6 前缀，开 v6 代理需要 |

明确**不装**：`iptables*`、`ipset`、`iptables-mod-tproxy`、`iptables-mod-extra`、`ip6tables-mod-nat`（全是 fw3 路线）、`libcap-bin`（mihomo 以 root 运行，不需要 setcap）。

## 2. USB3 / extroot / 文件系统（全部 =y）

| 符号 | 作用 |
|---|---|
| `kmod-usb-core` `kmod-usb3` | USB 主控（IPQ6018 xHCI；`kmod-usb2` 由依赖带入，不必单列） |
| `kmod-usb-storage` `kmod-usb-storage-uas` | U 盘/移动硬盘；UAS 对 USB3 SSD 盒子性能关键 |
| `block-mount` | extroot / fstab 挂载（`fstools` 为默认包） |
| `kmod-fs-ext4` + `e2fsprogs` | extroot overlay 本体（现 ext4 分区）；e2fsprogs 提供 mkfs/fsck 救盘 |
| `kmod-fs-f2fs` + `f2fs-tools` + `f2fsck` | 闪存友好文件系统，data 分区备选；f2fs-tools=mkfs，f2fsck=检查，两个都要 |
| `kmod-fs-exfat` + `exfat-fsck` + `exfat-mkfs` | Windows 移动硬盘互通 |
| `kmod-fs-ntfs3` | 内核态 NTFS 读写，**不要 `ntfs-3g`**（FUSE，吃 CPU、慢一半以上）；需格式化 NTFS 时才另加 `ntfs-3g-utils`（仅工具，不装 FUSE 本体） |
| `kmod-fs-vfat` + `dosfstools` | FAT32 U 盘兜底 |
| `kmod-nls-cp437` `kmod-nls-iso8859-1` `kmod-nls-utf8` | vfat/exfat 中文文件名编码 |
| `usbutils` `lsblk` `blkid` `fdisk` | lsusb / 查盘 / 分区，救盘必备 |
| `hdparm` `smartmontools` | 硬盘休眠参数 / USB SSD 健康检查（smartmontools 偏大，可降 =m） |

注：`luci-app-diskman` 等第三方磁盘管理不装，CLI 工具已够，少一个 feed 依赖。

## 3. 文件共享：Samba4

- `luci-app-samba4`（自动带 `samba4-server`、`samba4-libs`）+ `wsdd2`（Windows 网络发现，不装则资源管理器里看不到路由器）。
- 不开 AD 域控相关子选项（`CONFIG_SAMBA4_SERVER_AD_DC` 等保持默认关），家用共享用不上，白占体积。
- 取舍：`ksmbd`（内核态 SMB）体积小一个数量级、性能更好，但功能/兼容/权限模型弱于 Samba4；任务定 Samba4 就装 Samba4，**两者不要同时装**（抢 445 端口）。若日后只做简单共享，可换 ksmbd 省约 4–6MB 镜像体积。
- 共享目录只指向 USB data 分区，**不要共享 overlay/extroot 本体**。

## 4. VPN：WireGuard 必装，Tailscale 降级 =m

### WireGuard（=y，零犹豫）
`kmod-wireguard` + `wireguard-tools` + `luci-proto-wireguard`
内核态、体积约 0.3MB、性能碾压一切用户态方案。武汉电信 IPv6 前缀下可做入站回连（配合 DDNS），也可做站点互联/出口。没有不装的理由。

### Tailscale（=m，不进镜像）
- 官方 packages feed 有 `tailscale`（tailscaled+CLI 合一的 Go 二进制），LuCI 界面需第三方 `luci-app-tailscale-community`，不建议引入——CLI 配置一次即可。
- **为什么不 =y**：二进制未压缩约 30–40MB，squashfs 压缩后仍占约 12–18MB，是全清单最大的单项；且版本迭代快，编进镜像意味着每次升级都要重刷。`=m` 编成 apk、刷机后装进 extroot，升级只换包。
- **什么时候值得装**：无公网 IPv4/IPv6 入站、需要 NAT 穿透回连、或要 subnet router / exit node 且不想维护 WireGuard 对端时。能用 WireGuard + IPv6 DDNS 解决的场景，Tailscale 是冗余。
- **与 OpenClash 的冲突（装了必须处理）**：TUN 路由表与 OpenClash TUN/Fake-IP 抢默认路由；MagicDNS 与 dnsmasq-full 抢 DNS。启动参数至少 `--accept-dns=false`，并在 OpenClash 里把 tailscale 接口/100.64.0.0/10 段设为直连绕过；DERP 中继流量走代理会形成回环，需排除。默认不自启，手动 `tailscaled` 按需拉起。
- RAM：常驻约 30–60MB，1GB 内存无压力；压力在 flash 不在内存。

## 5. 性能 / 诊断工具

| 符号 | 用途 |
|---|---|
| `iperf3` | 内网测速（验证 USB/Samba/Wi-Fi 吞吐，别拿外网测速猜） |
| `htop` | 看 mihomo/ruby/samba 谁吃 CPU 内存 |
| `ethtool` | 网口协商速率/ offload 状态（IPQ6018 NSS 相关排查） |
| `tcpdump` | 抓包定位分流/DNS 问题；偏大，可 =m |
| `mtr` | 路由追踪（武汉电信出口质量排查） |
| `bind-dig` | DNS 诊断（Fake-IP 是否生效一眼看穿） |
| `jq` | 解析 mihomo API / 订阅 JSON |
| `nano` | 改配置（vim-full 太大，不装） |
| `openssh-sftp-server` | WinSCP/SFTP 传文件（SSH 本体用默认 dropbear，不装 openssh-server） |
| `zoneinfo-asia` | Asia/Shanghai 时区 |

## 6. LuCI / 中文 / 主题

- 基础：`luci` `luci-ssl` `luci-app-firewall` `luci-app-package-manager`（25.12 apk 系包名；旧版叫 `luci-app-opkg`，按实际分支二选一，片段里两个都写、不存在的会被 defconfig 丢弃——但要人工确认至少留下一个）
- 中文：`CONFIG_LUCI_LANG_zh_Hans=y` + 显式 `luci-i18n-*-zh-cn`（base/firewall/package-manager/samba4/sqm/ddns/upnp/ttyd/nlbwmon）。开 LANG 后 LuCI feed 通常自动选中对应 i18n，显式列出是防漏；OpenClash 自带中文，不需 i18n 包。
- 主题：`luci-theme-argon`（第三方 feed jerrykuku；新版已内置配置页，**不要再叠装旧的独立 `luci-app-argon-config`**，会文件冲突）+ 保留官方 `luci-theme-bootstrap` 作兜底（Argon 出问题时还能进后台）。只留一个第三方主题，不叠 material/aurora 等。
- 实用 app：`luci-app-ttyd`（网页终端，仅 LAN，设强密码）、`luci-app-nlbwmon`（流量统计，小）、`luci-app-ddns` + `ddns-scripts-services`（IPv6 DDNS 回连）、`luci-app-sqm` + `sqm-scripts` + `kmod-sched-cake`（装但**默认关**：CAKE 吃 CPU 且与 NSS/硬件加速、OpenClash tproxy 叠加需实测，武汉电信上行打满时才开来压 bufferbloat）、`luci-app-upnp`（miniupnpd-nftables，装但默认关，游戏/PT 需要时开）。
- 不装：`luci-app-statistics`/collectd 全家桶（写盘磨损 + 体积，htop+nlbwmon 已够）、各种测速/签到/广告过滤插件（adblock 与 OpenClash 规则重复，且用户已明确删过广告规则，不回加）。

## 7. 网络基础补强

- IPv6：`luci-proto-ipv6`（`odhcp6c`/`odhcpd` 为默认包，确认未被裁掉）
- `kmod-nft-offload`：fw4 流量卸载，默认多已带入；**软件 flow offload 与 OpenClash Fake-IP/TPROXY 叠加前先实测**，不要无脑开——IPQ6018 有 NSS 硬件加速路径，优先级以 LibWrt 的 NSS 配置为准（属其他单元，此处只保证包在）。
- 不装：`mwan3`（单线电信，用不上）、`kmod-bonding`、PPPoE 以外拨号协议包（电信 PPPoE 为默认 `ppp-mod-pppoe`，确认在即可）。

## 8. 体积估算（squashfs 压缩增量，arm64）

| 组 | 估算增量 | 说明 |
|---|---|---|
| 基础系统 + LuCI + ath11k Wi-Fi 驱动/固件 | 25–35MB | IPQ6018 固件本身大，这是底盘 |
| OpenClash 全家（插件+ruby+bash+curl/ip-full/dnsmasq-full 差量） | 5–8MB | ruby 是大头；mihomo core 不在此列（extroot） |
| USB + ext4/f2fs/exfat/ntfs3/vfat + 磁盘工具 | 2–3MB | kmod 为主 |
| Samba4 + wsdd2 | 4–6MB | 未压缩约 8–12MB；换 ksmbd 可省大半 |
| WireGuard | ~0.3MB | |
| iperf3/htop/ethtool/mtr/dig/jq/nano 等工具 | 1–1.5MB | tcpdump 若 =y 再 +0.5MB |
| LuCI 中文 + Argon + ttyd/nlbwmon/ddns/sqm/upnp | 2–3MB | |
| **镜像合计估算** | **约 42–57MB** | **96.5MB 分区内，余量充足** |
| Tailscale（若硬要 =y） | +12–18MB | 仍塞得下但不值，维持 =m |
| extroot 占用（不占镜像） | mihomo core+geo 40–65MB，Tailscale 包约 15–20MB | 8G overlay 绰绰有余 |

RAM 账（1GB）：mihomo 常驻约 60–120MB（规则量决定），Samba4 空闲约 20–40MB，Tailscale 若开 30–60MB，系统+LuCI 约 150MB——总占用远低于 1GB，1G swap 基本只是保险。

## 9. 编译后必须验证（防静默丢包）

`make defconfig` 后逐条 grep，缺一条就是 feed 没加对，不许带病出包：

```sh
for s in luci-app-openclash dnsmasq-full ruby-yaml kmod-tun kmod-inet-diag \
         kmod-nft-tproxy kmod-usb-storage-uas kmod-fs-ext4 kmod-fs-ntfs3 \
         luci-app-samba4 kmod-wireguard luci-theme-argon; do
  grep -q "^CONFIG_PACKAGE_${s}=y" .config && echo "OK  $s" || echo "MISS $s"
done
grep -q "^CONFIG_PACKAGE_tailscale=m" .config && echo "OK  tailscale=m"
# dnsmasq 必须被 dnsmasq-full 顶掉
grep "^CONFIG_PACKAGE_dnsmasq" .config
```

刷机后在路由器上验证：`ls /dev/net/tun`、`lsmod | grep -E 'tun|inet_diag|nft_tproxy|wireguard'`、`mount | grep overlay`（确认 extroot 已挂）、OpenClash 日志无 ruby/dnsmasq 报错。

## 10. 来源

- OpenClash 官方 README 依赖表与 fw4 安装命令：https://github.com/vernesong/OpenClash
- OpenClash Makefile 硬依赖（v0.48.002）：https://github.com/vernesong/OpenClash/blob/master/luci-app-openclash/Makefile
- 其余包名（kmod-fs-ntfs3、samba4-server、tailscale、luci-i18n-*-zh-cn、CONFIG_LUCI_LANG_zh_Hans）经 OpenWrt packages/LuCI feed 常规命名核对；`luci-app-package-manager` vs `luci-app-opkg`、Argon 新版内置配置页两点需在实际编译分支上以 defconfig 结果为准。
