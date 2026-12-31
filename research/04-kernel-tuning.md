# 单元4：内核调优（IPQ6018 / CMIOT AX18）

> 设备：CMIOT AX18，IPQ6018（4×Cortex-A53），RAM 改 1GB；现行 LibWrt 25.12 / 内核 6.12.122，OpenClash（mihomo）Fake-IP，Fake-IP 段与既有 YAML 不动。
> 配套：`scripts/tuning.sh`（可直接跑、强制非交互、幂等）、`config/99-router-tuning.conf`（sysctl 片段，与脚本内嵌内容一致）。
> 日期：2027-01-01。web 核实来源见文末。

## 0. 结论先行

1. **代理流量永远吃不到硬件加速。** 无论 TPROXY 还是 TUN，mihomo 都在路由器本地终结连接再自己发起出站连接；ECM / flowtable 只加速**转发**流（LAN→WAN 直连）。所以一切加速的前提是 **OpenClash「实验性：绕过中国大陆 IP」开启**，让直连流量不进 mihomo 内核、走内核转发，才有资格被 ECM/flowtable 接管。绕过不开，加速开得再多也只加速空气。
2. **两条固件路线二选一，调优不可混搭：**
   - **A 路线（现行，vanilla LibWrt/OpenWrt 25.12）**：无 NSS。官方 OpenWrt 不带 NSS 栈（`qca-nss-drv`/`qca-nss-ecm` 为闭源固件+侵入式补丁）；IPQ60xx 的 PPE 硬件 flowtable offload 只有 2026-10-26 后的 snapshot 有，**25.12 没有**。所以 A 路线只有：软件 flow offload + packet steering + IRQ 亲和 + BBR（只作用于 mihomo 出站）。
   - **B 路线（社区 NSS 构建，如 qosmio openwrt-ipq）**：ECM 接管直连转发与 Wi-Fi，CPU 近乎空闲；但必须关 OpenWrt 自带 flow offload / packet steering 的冲突项，SQM 只能用 NSS 版 `nssfq_codel`，普通 CAKE/fq_codel 会被绕过失效。
3. **Fake-IP（增强）+ TPROXY 是性能最优解，不要 TUN。** TUN 多一层虚拟网卡拷贝与用户态协议栈处理，且更易与硬件加速/策略路由冲突；此前缺 `kmod-tun` 其实不影响 TPROXY 路线。云编译应补 `kmod-nft-tproxy`（+`kmod-nft-socket`），`kmod-tun`/`kmod-inet-diag` 作为兜底一并编入。
4. **BBR 只影响路由器本机发起的 TCP**，即 mihomo→节点（VLESS/Reality 的 TCP 腿）与路由器自身下载；LAN 客户端的 TCP 拥塞控制由客户端决定，改路由器 sysctl 无效。Hy2/TUIC 是 UDP，BBR 无关，靠 UDP 缓冲区与 mihomo 自身拥塞控制。
5. **SQM 与 offload 目标相反**：要低 bufferbloat 就关 offload 上 CAKE（A 路线）或 `nssfq_codel`（B 路线）；要满速 NAT 就开 offload 关 SQM。千兆线 + 软件 CAKE 在 A53 上会先把单核打满——带宽 ≥500M 且常满速下载时，A 路线不建议软件 SQM。
6. 默认档位按用户偏好取**最强性能**：governor=performance（温度可控前提下）、packet steering 开、IRQ 按名绑核、conntrack 拉满到 1GB RAM 适配值。脚本 `PROFILE=balanced` 可降档。

## 1. 流量路径与加速边界（先搞清再调）

```
LAN 客户端
  ├─ 命中绕过大陆（nft set china_ip_route return）→ 内核转发/NAT ──→ ECM(B) / flowtable(A) 可加速
  ├─ Fake-IP 198.18.0.0/16 / 需代理 → mangle TPROXY → 本地 socket → mihomo 规则
  │        └─ mihomo 出站（VLESS-TCP / Hy2-UDP）→ WAN   ← BBR/UDP缓冲只作用于这一腿
  └─ DIRECT 规则但进了 mihomo 的流量 → mihomo 本地转发，同样吃不到加速（纯 CPU 拷贝）
```

要点：

- ECM 的工作方式：前几包走 Linux 栈，ECM 学到五元组后把规则下发 NSS 固件核，**之后该流不再触碰 Linux 网络栈**——nft 计数、tc qdisc、限速、DSCP 标记全部看不见它。这是 NSS 与 SQM/限速/统计冲突的根源，不是 bug。
- 软件 flow offload（nft flowtable）同理：已建立流绕过完整 netfilter 路径，规则/统计/SQM 对其失效。
- 因此「直连流量要不要被看见」决定加速开关：需要 per-device 限速、流量统计、CAKE 整形 → 关加速；只要快 → 开加速且接受看不见。
- OpenClash 绕过大陆的原理：fw4 的 `openclash`/`openclash_mangle` 链对 `china_ip_route` 集合命中直接 `return`，流量不进内核（mihomo）。代价：这些域名返回真实 IP、走本地 DNS 解析；个别站点异常时用黑名单例外。Steam 下载 CDN 等大流量直连务必确认走绕过，否则 mihomo 单进程拷贝成为瓶颈（现行 Clash 测速 25MB/s≈200Mbps 量级与此一致——先查直连是否进了 mihomo，再谈内核调优）。

## 2. OpenClash 接入方式：TPROXY vs TUN vs Redir

| 方式 | TCP | UDP/QUIC | 原始目的地址 | 性能 | 冲突面 |
|---|---|---|---|---|---|
| Redir（REDIRECT） | ✓ | ✗ 基本漏 | 被改写，靠 SO_ORIGINAL_DST | 中 | 小，但 UDP 漏代理 |
| **TPROXY（Fake-IP 增强）** | ✓ | ✓ | 保留 | **最高**（零拷贝改道到本地 socket） | 需 `kmod-nft-tproxy`+策略路由 `ip rule fwmark … table 100`；`rp_filter` 须 loose/off |
| TUN（Fake-IP 混合/ TUN 模式） | ✓ | ✓ | 保留（L3 捕获） | 最低（虚拟网卡+用户态栈，GSO 可缓解） | 与 VPN/策略路由/硬件加速冲突最多；捕获路由器本机流量 |

裁决：**Fake-IP（增强）= TPROXY 为主**；仅当某类流量 TPROXY 抓不到（如路由器本机、特殊 UDP）才叠加 TUN 混合模式。云编译必备模块：

```
kmod-nft-tproxy  kmod-nft-socket  kmod-tun  kmod-inet-diag
kmod-tcp-bbr     kmod-sched        # sch_fq / sch_cake / sch_fq_codel
kmod-sched-core  kmod-ifb          # SQM 下行整形（A 路线）
# B 路线另加: kmod-qca-nss-drv* kmod-qca-nss-ecm kmod-qca-nss-drv-qdisc
#             kmod-qca-nss-drv-igs kmod-nss-ifb ath11k-nss nss-firmware
```

内核 config 侧确认：`CONFIG_NF_TABLES`、`CONFIG_NFT_TPROXY`、`CONFIG_IP_ADVANCED_ROUTER`（策略路由）、`CONFIG_TCP_CONG_BBR`、`CONFIG_NET_SCH_FQ`、`CONFIG_NET_SCH_CAKE`、`CONFIG_RPS`/`CONFIG_XPS`、`CONFIG_NF_CONNTRACK`。注意 vanilla OpenWrt 默认**不带 sch_fq**，只设 `default_qdisc=fq` 而无模块会静默失败——脚本会探测模块存在性，缺失时回落 `fq_codel`（BBR 在 fq_codel 下也能工作，pacing 精度略差）。

TPROXY 配套 sysctl：`net.ipv4.conf.all.rp_filter=2`（loose）或对 lan/wan 置 0，否则回程包因源址校验被丢；`net.ipv4.ip_forward=1`。OpenClash 自己维护 fwmark 规则时不要手工重复添加 `ip rule`。

## 3. 加速冲突矩阵（核心表）

| 组合 | A 路线 vanilla | B 路线 NSS | 说明 |
|---|---|---|---|
| flow_offloading（软件） | **1**（无 SQM 时） | **0** | NSS 与 OpenWrt 自带 offload 处理方式冲突，可致失效/故障 |
| flow_offloading_hw | 0（25.12 无 PPE 支持，开了无益可能有害） | 0 | snapshot 的 PPE flowtable 是另一回事，届时再评 |
| packet_steering | 1（多核分摊 softirq） | 0 或保留构建自带值，勿与 smp_affinity 双写 | steering 脚本会覆盖手写 rps_cpus |
| irqbalance | 关（ARM 上识别网络 IRQ 不准） | 关 | 用按名绑核脚本替代 |
| SQM CAKE/fq_codel（软件） | 可用，须关 flow offload | **失效**（流量绕过 qdisc） | B 路线改 `sqm-scripts-nss` |
| SQM NSS（nsstbl+nssfq_codel） | 无 | 可用，零 CPU | 无 CAKE、无多类分类；`accel_mode 0`=已卸载 |
| per-device 限速/统计 | 可用（关 offload） | 失效（ECM 绕过 nft/tc） | 临时停 ECM：`echo 1 > /sys/kernel/debug/ecm/front_end_ipv4_stop`（v6 同理）+ `defunct_all` |
| BBR/fq | mihomo 出站有效 | 同左 | 与加速不冲突（本机 socket 不被 ECM 接管） |
| Wi-Fi 加速 | ath11k 软件路径 | ath11k-nss + `dev.nss.general.redirect=1` | B 路线 Wi-Fi 转发也卸载 |

ECM 运维要点（B 路线）：

- 停加速不卸载模块：写 `front_end_ipv4_stop`/`front_end_ipv6_stop`=1，再 `echo 1 > /sys/kernel/debug/ecm/ecm_db/defunct_all` 清已加速流；恢复写 0。此法不持久，重启/ECM 重启后失效——持久化靠 `/etc/config/ecm` 的 `acceleration_engine` 或 rc.local。
- `accel_delay_pkts`（ecm_classifier_default）：默认构建脚本设 1，即第 2 包起加速；调大可让短流不进 NSS（省下发开销），长流无影响。保持 1。
- 桥接加速需要 `net.bridge.bridge-nf-call-iptables=1`（及 ip6tables），ECM init 脚本自动处理，勿手工关。
- 已知坑：部分平台 ECM/PPE 对非普通出口（DS-Lite、VLAN+NAT）会静默丢新 TCP 连接；AX18 为普通 PPPoE/以太 WAN 时风险低，但若出现「个别站点偶发打不开、停 ECM 即好」，先停 IPv4 前端定位，再考虑 `acceleration_engine=sfe` 降级。

## 4. 中断亲和 / RPS / XPS

原则：**按 IRQ 名字匹配，绝不硬编码 IRQ 号**（号随构建/启动漂移，论坛里写死 17/33/64 的脚本换固件即错位）。脚本 `tuning.sh` 已按名实现下表，找不到的名字跳过并打日志。

IPQ60xx（B 路线 NSS，源自社区 smp_affinity 脚本）：

| IRQ 名 | 绑核 |
|---|---|
| nss_queue0/1/2/3 | CPU0/1/2/3 |
| ppdu-end-interrupts-mac1 / mac2 | CPU1 / CPU2 |
| reo2host-status | CPU0 |
| ce*（crypto engine） | CPU3 |
| xhci-hcd:usb1 | CPU3 |
| nss_empty_buf_sos 等 | CPU0 |

A 路线（vanilla EDMA）：上游已为 IPQ60xx 加 smp_affinity 服务——EDMA threaded NAPI 默认全挤 CPU0 会饿死 RX fill ring，官方做法 RX→CPU1、TX→CPU2。**若固件已带该服务，不要再叠加手写绑核**（脚本探测 `/etc/init.d/smp_affinity` 存在则只补缺失项并提示）。ath11k 的 ppdu/reo 中断同理优先用固件自带分配。

RPS/XPS：

- 通过 UCI `network.globals.packet_steering` 控制（0 关 / 1 开 / 2 全核），由 packet_steering 服务写 `rps_cpus`/`rps_flow_cnt`；手写 `/sys/class/net/*/queues/rx-*/rps_cpus` 会被服务覆盖，不要双写。
- 已知限制：qca_edma + DSA 下，DSA 用户口（lan1/wan）的 rps_cpus 可能被忽略（queue_mapping 超出单 RX 队列范围，`get_rps_cpu` 静默跳过）——所以 A 路线 steering 收益要实测，不保证。脚本只设 UCI 并在验证段打印实际 rps_cpus。
- XPS：脚本对物理口 tx 队列按队列号轮转绑核（tx-q → CPU q%4），与 EDMA 多队列对齐；单队列口自动跳过。
- irqbalance 与手工亲和互斥：关 irqbalance（脚本探测并停用其 init 服务，若存在）。

## 5. CPU governor / 频率

- IPQ6018 cpufreq 可用 governor 以实机 `scaling_available_governors` 为准（常见 performance/schedutil/ondemand/powersave 的子集）。
- **performance**：转发与 mihomo 延迟最稳、吞吐上限最高；代价功耗与发热。AX18 散热一般，须看温度：脚本打印 thermal zone 温度，>85°C 建议降回 schedutil 并查散热。用户偏好最强性能，默认 performance，`PROFILE=balanced` 用 schedutil。
- schedutil 若用：`up_rate_limit_us` 调小（500）让升频更快，避免突发流量先丢包再升频。
- 不要超频：IPQ6018 频率表由 DTS/固件定，调优脚本不碰 opp 表。

## 6. conntrack / 缓冲区（1GB RAM 适配）

- `nf_conntrack_max=131072`（1GB RAM；每条约数百字节+哈希开销，峰值内存约 50–80MB，可接受；512MB 机型应减半）。哈希桶 `nf_conntrack_buckets` 运行时只读，须启动参数 `nf_conntrack.hashsize=32768`（云编译可写进内核 cmdline 或模块参数），脚本只读打印不强写。
- 超时收紧防表被 TIME_WAIT/UDP 残流占满：tcp_established 7200（默认 5 天量级太长）、tcp_time_wait 30、udp 30 / udp_stream 120、icmp 10。注意：过短会断长连接心跳（SSH/推送），7200 是保守值。
- mihomo 高并发：`net.core.somaxconn=4096`、`net.ipv4.tcp_max_syn_backlog=4096`、`net.core.netdev_max_backlog=8192`。
- Hy2/QUIC（UDP）与 VLESS（TCP）出站缓冲：`net.core.rmem_max/wmem_max=16777216`，`tcp_rmem/tcp_wmem` 上限 16MB，`udp_rmem_min/udp_wmem_min=16384`。1GB RAM 下单 socket 上限 16MB 需配合并发意识——是上限非预分配，安全。
- `tcp_fastopen=3`、`tcp_mtu_probing=1`（防 PMTU 黑洞，代理链路常见）、`tcp_slow_start_after_idle=0`、`tcp_notsent_lowat=131072`、`tcp_keepalive_time=600`、`tcp_fin_timeout=15`、`tcp_tw_reuse=1`（仅出站）。
- `net.core.default_qdisc`：有 sch_fq 用 `fq`，否则 `fq_codel`；开了 SQM 的接口由 SQM 脚本接管 qdisc，此默认值只影响其余接口。
- `vm.swappiness=10`（有 1G swap 分区但不应常态换出 mihomo）、`vm.vfs_cache_pressure=50`。
- **不设**：`tcp_timestamps=0`（伤 BBR/PAWS）、`rp_filter=1`（伤 TPROXY）、`nf_conntrack_tcp_loose` 乱改、各类「一键优化」里的 `tcp_mem` 极端值。

完整片段见 `config/99-router-tuning.conf`，每行带注释与风险标注；脚本应用时逐键探测 `/proc/sys` 存在性，缺失跳过不报错。

## 7. SQM 决策

| 场景 | 选择 |
|---|---|
| 带宽 ≤300M、游戏/会议多、bufferbloat 明显 | A：CAKE（wan 整形 95% 线速）+ 关 flow offload；B：sqm-scripts-nss（fq_codel + nss 脚本，95% 线速） |
| 带宽 ≥500M、常满速下载、CPU 已被 mihomo 占用 | 关 SQM，开 offload/ECM；bufferbloat 靠运营商侧与终端 BBR 缓解 |
| 需要 per-device 限速 | A 且关 offload；B 必须停 ECM（等于放弃 NSS 优势，慎选 B） |

验证 SQM 是否真在整形：`tc -s qdisc show dev wan`（及 `ifb@wan`）计数增长；B 路线应看到 `nsstbl`+`nssfq_codel` 且 `accel_mode 0`，若看到普通 `fq_codel`/`mq` 说明走的是软件路径、会被 ECM 绕过。waveform bufferbloat 测试 A 级为目标，但满速档位下不追求。

## 8. 脚本用法（tuning.sh）

```sh
# 路由器上直接跑（自动探测 A/B 路线，默认最强性能档）
sh tuning.sh
# 只看将要做什么，不写任何东西
DRY_RUN=1 sh tuning.sh
# 均衡档（schedutil + 保守 conntrack）
PROFILE=balanced sh tuning.sh
# 强制路线 / 带 SQM（单位 kbit/s，上下行；仅生成配置提示不自动启 SQM 服务）
ROUTE=nss sh tuning.sh
ROUTE=vanilla SQM_DOWN_KBIT=285000 SQM_UP_KBIT=47500 sh tuning.sh
# 只验证现状
sh tuning.sh check
# 回滚（恢复脚本备份的 sysctl/UCI/governor）
sh tuning.sh rollback
```

行为保证：非交互（无 read、无确认）、幂等（重复跑结果一致）、逐项探测缺失跳过、写前备份到 `/etc/router-tuning-backup/`（sysctl 文件、UCI 导出、governor 原值）、UCI 变更后仅在值变化时 reload firewall（OpenClash 有 fw 钩子会重建规则；若担心断流可 `RELOAD_FIREWALL=0` 后手动 reload）。脚本不改 OpenClash YAML、不动 Fake-IP 段、不写 IRQ 号。

## 9. 验证方法（每项都要有证据，不许只看开关）

| 项 | 方法 | 通过标准 |
|---|---|---|
| 直连绕过 mihomo | 下载大文件时看 mihomo `/connections` 无该连接 + nft `china_ip_route` 计数增长 | 直连流量不进内核 |
| ECM 生效（B） | `cat /sys/kernel/debug/ecm/ecm_nss_ipv4/accelerated_count`（路径以实机为准）前后差；`top` 看 CPU | 计数增长且满速时 CPU 空闲 >70% |
| flowtable 生效（A） | `nft list ruleset \| grep -A3 flowtable`；满速转发时 softirq 分布 | 有 flowtable 且单核不满 |
| TPROXY 生效 | `nft list chain inet fw4 openclash_mangle` 计数；mihomo 连接类型显示 TProxy | UDP/QUIC 也被捕获、无泄漏 |
| BBR 生效 | `sysctl net.ipv4.tcp_congestion_control`；`ss -tin` 看 mihomo 出站连接含 bbr | 新连接为 bbr（旧连接不切换） |
| IRQ 亲和 | 两次 `cat /proc/interrupts` 间隔 10s 做差 | nss_queue/edma 中断分散多核，非全挤 CPU0 |
| governor/温度 | `cat scaling_governor`、thermal zone | performance 且温度 <85°C |
| conntrack | `cat /proc/sys/net/netfilter/nf_conntrack_count` vs max | 峰值 < max 的 70% |
| 吞吐/延迟 | 有线 iperf3（LAN↔WAN 侧）、speedtest、waveform bufferbloat；A/B 各测 3 次取中位 | 与改前基线对比，有数才算数 |
| SQM（若开） | `tc -s qdisc show` 计数 + bufferbloat 等级 | 限速值真实生效（设 5M 测试法可快速证伪） |

基线纪律：改前先跑 `sh tuning.sh check` 存档输出，改后同命令对比；一次只改一档（先 sysctl+亲和，再 offload 开关），出问题用 rollback 回退，不要叠加排查（此前 OpenWrt 配置被多轮审计改坏的教训）。

## 10. 风险清单

- **高**：B 路线 ECM 与限速/统计/SQM 软件版互斥——功能「装了没效果」且无报错，排查时先查 `/sys/kernel/debug/ecm` 是否存在。
- **高**：flow offload 开启后 nft 规则对已建立流失效，含 OpenClash 的部分 mangle 规则；若出现「改规则不生效、重启连接才生效」，先关 offload 复测。
- **中**：firewall reload 瞬间 OpenClash 规则重建，存量代理连接可能短暂中断；选低峰执行或 `RELOAD_FIREWALL=0` 手动择机。
- **中**：performance governor 长时满载发热，AX18 无主动散热；温度监控不到位可能降频/不稳定。
- **中**：conntrack 超时收紧对长心跳连接（推送、SSH、游戏挂机）的影响，7200s 已保守，勿再降。
- **低**：BBR 对某些丢包型链路不如 cubic 的个案存在；以 mihomo 节点实测为准，可单连接 `TCP_CONGESTION` 覆盖，脚本保留 `BBR=0` 开关。
- **低**：packet steering 在 EDMA+DSA 下可能无收益甚至负收益（跨核 IPI/缓存失效）；实测对比后可用 `STEERING=0` 关闭。
- 未验证项：本机实机 IRQ 名单、governor 列表、ECM debugfs 路径、PPE snapshot 实际表现——均需上机 `check` 后回填，脚本已做探测兼容但不保证名字全中。

## 11. 来源（web 核实）

- OpenWrt Wiki《Unsupported: NSS acceleration》：官方不支持 NSS、PPE flowtable 仅 2026-10-26 后 snapshot（25.12 无）。https://openwrt.org/unsupported/nss_acceleration
- qosmio 系 NSS fork 说明（IPQ807x/6018、NSS 与 packet steering/flow offload 冲突）。https://github.com/Gaojianli/immortalwrt-ipq
- ECM 绕过 Linux 栈致限速失效及 `front_end_ipv4_stop` 停法。https://forum.openwrt.org/t/luci-app-trafficctl-per-device-traffic-monitoring-control-internet-wifi-block-shape-rate-limit-telegram-bot/250531.md?page=3
- sqm-scripts-nss：`nsstbl`+`nssfq_codel`、`accel_mode 0`、需 `kmod-qca-nss-drv-qdisc`/`-igs`。https://github.com/juliusbairaktaris/sqm-scripts-nss/blob/HEAD/README.md
- SQM 被 NSS 绕过的论坛实证。https://forum.openwrt.org/t/sqm-not-seeming-to-work/222991?page=2
- IPQ60xx smp_affinity 按名绑核脚本（nss_queue0-3→CPU0-3 等）。https://forum.openwrt.org/t/qualcommax-nss-build/148529?page=280
- 上游 IPQ60xx EDMA 绑核（RX CPU1/TX CPU2、threaded NAPI 挤 CPU0 问题）。https://git.freifunk-franken.de/mirror/openwrt/src/commit/f9cfce5ee791d2bd69b0659ff1a51a20126b89fb/target/linux/qualcommax/ipq807x/base-files
- packet steering 与 EDMA/DSA rps_cpus 被忽略的分析。http://lists.openwrt.org/pipermail/openwrt-devel/2026-October/045195.html
- flow offload / packet steering / SQM 冲突与 UCI 写法。https://embedai.com.cn/en/posts/openwrt-software-acceleration
- OpenWrt 无 sch_fq、BBR 靠 kmod-tcp-bbr + fq_codel 亦可。https://git.r4ven.me/openwrt/luci-app-ocserv/src/tag/v0.3.0/README.md
- OpenClash 绕过大陆（china_ip_route return、不进内核）原理。https://deeprouter.org/article/experimental-bypass-china-ip-without-dnsmasq-mihomo
- OpenClash Fake-IP 增强 + 绕过大陆的成套设置。https://github.com/Aethersailor/Custom_OpenClash_Rules/wiki/OpenClash-%E8%AE%AE%E7%BD%AE%E6%96%B9%E6%A1%88
- TPROXY/Redir/TUN 机制对比。https://aiya.de5.net/t/topic/192?tl=en
- ECM init 脚本（front_end_stop、defunct_all、accel_delay_pkts=1、bridge-nf-call、dev.nss.general.redirect）。https://gh-proxy.com/https://github.com/zanjie1999/lean221118/raw/refs/heads/master/package/qca/nss/qca-nss-ecm-64/files/qca-nss-ecm.init
