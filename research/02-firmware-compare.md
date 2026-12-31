# 单元2：其他 IPQ60xx 固件取长补短（VIKINGYFY / breeze303 / ImmortalWrt / QWRT / Kwrt / googlewmb）

核实日期：2027-01-01（web 复核；上一份全景报告为 2026-12-31，见 `~/workspace/research_notes/cmiot-ax18-firmware-20261231-1737/report.md`，本文只做增量核实 + 面向自编译的拆解，不重复全景结论）

本机前提（决定借什么、不借什么）：CMIOT AX18 / IPQ6018，RAM 已改 1GB，rootfs 96.5MB 扩容分区，USB3.0，主用途 OpenClash 透明代理 + 全屋路由 + Wi-Fi 主力。当前基线已是 LibWrt 25.12-nss（内核 6.12.122，满血 NSS ECM/DP + ath11k Wi-Fi NSS offload），云编译目标是把 kmod-tun / kmod-inet-diag / OpenClash 等编进固件、告别手动解包。所以本文的判断标准只有一条：**对 LibWrt 25.12-nss 自编译有没有可直接拿的包、补丁、调优，且不破坏 NSS 数据面。**

## 结论先行

1. **六家没有一家值得整包替换基线。** VIKINGYFY owrt 内核最新（6.18.68）但 Wi-Fi 走 CPU、无 NSS Wi-Fi offload；ImmortalWrt 官方无 cmiot_ax18 镜像；QWRT 本机版停更 3 年；Kwrt 内存预留和软件源都有硬伤；breeze303 的 IPQ60XX 包停在 2026-02/04；googlewmb 至今 0 个 Release。整包换 = 用已验证的满血 NSS 换一堆新变量，不划算。
2. **真正值得借的是零件，按价值排序：**
   - **P0（直接进自编译配置）**：ImmortalWrt 的 apk 镜像源持久化 + mac80211 backports 思路；VIKINGYFY/ZqinKing 的 kmod 归档随固件发布做法；googlewmb 的 eBPF/BTF 内核配置清单（为 dae 预留，不必预装 dae）；Kwrt 的「纯净基底 + 同批 kmod 源」模式（模式借、源不借）。
   - **P1（选装插件层）**：VIKINGYFY 的 luci-app-diskmanager、wolultra、homeproxy（sing-box 备选代理）；googlewmb 的 NATMap/STUNTMAN、ddns-go、smartdns/mosdns 选型；ImmortalWrt packages/luci feed 本身（LibWrt 已在用，保持跟随）。
   - **P2（观察/实验分支）**：PPE flowtable + qca-ppe-qos + fullconenat-sonic（VIKINGYFY 路线）、ath11k AQL 补丁、dae/daed。**这三样都和当前 NSS ECM 数据面互斥或部分互斥，只能做实验分支 A/B，不能叠进主力固件**（理由见各节，这是本文最重要的技术判断）。
3. **明确不借**：Kwrt 的 WLAN.HK 2.12 固件（85MB 内存预留）与删签名校验的软件源用法；googlewmb 的连接数 655550 与多 feed 去重 hack；breeze303 的 512M 内存档位（1GB 机器用满血档）；VIKINGYFY 每日包的无密码默认与 AI 拼凑式上游跟踪；QWRT 的任何闭源组件（借不了，也不该借）。

## 总览表

| 家 | 2027-01-01 核实状态 | 内核/加速 | 对自编译的定位 |
|---|---|---|---|
| VIKINGYFY owrt | 每日构建，2026-12-31 包内核 6.18.68，cmiot_ax18 factory 56.3MB；仓库默认分支 owrt，README 自称「ImmortalWRT AI Edition」 | 6.18 + PPE 有线流加速，Wi-Fi 过 CPU | PPE/QoS/插件零件库 + CI 做法；不做基线 |
| breeze303 | IPQ60XX-WIFI 停在 2026-02-14（6.12.69），NOWIFI 停在 2026-04-10（6.12.80），近期只更新其他平台 | 6.12 + 有线 NSS | 历史参考（CI 结构/factory 生成）；无新零件 |
| ImmortalWrt 官方 | 25.12.0 已发布：内核 6.12.87、mac80211 backports 6.18.26、opkg→apk、qualcommax 扩 IPQ50xx/60xx；仍无 cmiot_ax18 官方镜像 | 6.12，无 NSS（PPE 仅 OpenWrt snapshot） | 上游生态：feed、apk、backports；LibWrt 已在吃 |
| QWRT | 本机 R23.10.1（2023-10）仍是公开最新；QWRT 线本身在其他机型有更新，AX18 无新版 | 4.4.60 QSDK，qcawifi + 厂商 NSS 全栈 | 仅作无线调校对照组；代码零可借 |
| Kwrt | cmiot_ax18 有专用目录，2026-12-26 包 factory 45.8MiB；25.12 分支仍用 opkg + 自建源 | 6.12 系 + NSS/ECM，ath11k 6.18.55，无线固件 WLAN.HK 2.12 | 模式参考（纯净基底/在线定制/kmod 源）；源与固件不借 |
| googlewmb qca-all-in-one | 2026-09-07 建仓，6 stars，**0 Release**（复核仍如此），双线 LibWrt 25.12-nss / VIKINGYFY owrt | 6.12 NSS 或 6.18 PPE + Daed/eBPF | eBPF 配置清单 + 插件选型参考；整合方式不借 |

---

## 1. VIKINGYFY owrt（PPE，6.18）

状态复核：仓库默认分支 `owrt`，README 明示「owrt 为多平台通用，MTK、QCA、QCB 带有满血 PPE 驱动」，源码取自 JiaY-shi、JuliusBairaktaris/openwrt-ppe-nss、pbs05/ponwrt 等多个个人仓库，自称「ImmortalWRT AI Edition：纯科技！零手工！」。OpenWRT-CI 每日包 2026-12-31 版内核 6.18.68，预装 homeproxy、qca-ppe-qos、samba4、diskmanager、fullconenat-sonic、gecoosac，192.168.10.1 无密码。下游客的同源构建（如 wii-me 的 AX6600、ZqinKing 的 zn_m2）印证其插件集：luci-app-qca-ppe-qos、luci-app-fullconenat-sonic、luci-app-homeproxy、luci-app-nikki、luci-app-easytier、luci-app-oaf、luci-app-pbr、luci-theme-aurora 等，且普遍附带 **kmods 归档包**随 Release 发布。

### 可借鉴

- **kmod 归档随固件同批发布（P0，做法）**：ZqinKing 等同源 CI 在 Release 里附 `kmods_<device>_immwrt_<kernel>_<date>.tar.gz`。这正是本机当前痛点的解法——LibWrt 现成包缺 kmod-tun/kmod-inet-diag 且 apk 源 kmod 与固件内核 hash 不匹配。自编译时应把全部 kmod 编译产物（或至少 tun/inet-diag/wireguard 等常用件）与固件同批归档发布，之后装任何 kmod 不求人。
- **插件选型（P1）**：`luci-app-diskmanager`（4IceG mini-diskmanager，替代老 diskman，USB3.0 挂盘场景）、`luci-app-wolultra`、`luci-app-homeproxy`（sing-box 核心，作为 OpenClash 之外的第二代理栈备选，二选一常驻、不要双开）、`luci-theme-aurora`（laipeng668 的 LibWrt 包也已用它做默认主题，生态一致）。VIKINGYFY/packages 仓库把这些插件单独维护并出 aarch64_cortex-a53 的 apk 包，可作 feed 参考，但版本是其个人适配（20261230-r1 式编号），优先用上游原仓。
- **PPE + fw4 flowtable 的标准栈思路（P2，实验分支）**：PPE 走内核标准 `flow_offloading_hw` 接口，与 fw4 规则、OpenClash 分流豁免的同构性确实优于 ECM 黑盒；`luci-app-qca-ppe-qos` 把 QoS 卸载到 PPE，`fullconenat-sonic` 在 nftables 层做 FullCone。这条路线与 OpenWrt 主线 2026-10-26 合并的 PPE offload（PR #24806）同源，是长期方向。**但它和 NSS ECM 是二选一的数据面**：选 PPE 就放弃 NSS Wi-Fi offload（千兆 Wi-Fi 时 CPU 占用从个位数涨到 14–18% 量级，见上一份报告第 9 节基准），且 PPE QoS/FullCone 的规则在 ECM 模式下根本不生效。结论：值得在实验分支验证「PPE 有线 + ath11k CPU Wi-Fi」在本机的实际 CPU/延迟，再决定，不进主力。
- **Detached BTF（vmlinux-btf）**：其下游构建带独立 BTF 包，为 eBPF 程序（dae/honk 类）提供 CO-RE 支持。体积小、零运行时成本，自编译可顺手开启，为将来试 dae 留门。

### 不可取

- **每日包 + AI 拼凑上游**：来源含多个个人仓库、变动极快、无机型级实测背书。作为零件库可以，作为主力基线等于把稳定性外包给不可审计的流水线。
- **无密码默认登录 + 已知 Wi-Fi 密码（OWRT/12345678）**：自编译必须改掉，这类默认在全屋主力路由上是实打实的安全洞。
- **「满血 PPE」话术掩盖 Wi-Fi 无 offload**：有线线速没问题，但本机是 Wi-Fi 主力，短板正打在用途上。
- **6.18 内核本身**：新内核的收益（驱动、安全修复）真实存在，但 LibWrt 的 NSS 栈绑在 6.12 上；为追 6.18 放弃满血 NSS，是拿已验证的核心能力换边际收益。等 LibWrt 或 PPE+NSS 路线（Julius 的 ppe-nss，Linux 7.3、无 cmiot_ax18 镜像且 IPQ60xx 未实测）成熟再评估。

来源：https://github.com/VIKINGYFY/immortalwrt ；https://github.com/VIKINGYFY/OpenWRT-CI/releases/tag/IPQ60XX-WIFI-YES-VIKINGYFY-owrt-26.12.31-04.13.05 ；https://github.com/VIKINGYFY/packages ；https://github.com/ZqinKing/wrt_release/releases ；https://github.com/wii-me/ImmortalWrt-AX6600 ；https://openwrt.org/unsupported/nss_acceleration

## 2. breeze303

状态复核：与上一份报告一致，无变化。IPQ60XX-6.12-WIFI 内核 6.12.69、源码停在 2026-02-14；IPQ60XX-6.12-NOWIFI 内核 6.12.80、停在 2026-04-10；仓库近期活动在 x86/W1701K 等其他平台。它曾是 LibWrt 官方推荐的四个云编译项目之一（breeze303、ZqinKing、laipeng668、VIKINGYFY/OpenWRT-CI），但 IPQ60XX 线已实质停滞近一年。

### 可借鉴

- **CI 结构（历史参考）**：WIFI/NOWIFI 双配置分离、Release 说明里固定写清源码仓库+分支+内核版本+最后一次上游提交（作者/时间/hash）。自编译的 Release 模板可照此格式——可追溯性是这类固件最缺的东西，它做得规范。
- **factory 镜像生成**：其停更前的最后一次相关提交正是「Modify factory image generation for ipq60xx」（2026-02-14，Roc Lai）。自编译出 factory.ubi 时若遇布局问题，这是可查的参考点（但 laipeng668 的现行包已解决同一问题，优先看现行实现）。

### 不可取

- **包本身**：8–11 个月未更新的 IPQ60XX 固件，内核、无线固件、插件全过期，没有新刷的理由；同源的 laipeng668 包全面取代它。
- **512MB 内存优化档位**：其配置面向 512MB 机器（ATH11K_MEM_PROFILE_512M 类档位）。本机 1GB 应使用满血内存档位（更大的 ath11k/NSS 缓冲），抄它的内存调优等于自废一半 RAM。同理，任何面向 256/512MB 的精简（砍 USB、砍插件）都不适用于本机。

来源：https://github.com/breeze303/openwrt-ci/releases ；https://github.com/LiBwrt/LibWrt

## 3. ImmortalWrt 官方

状态复核：25.12.0 已正式发布——内核 6.12.87（全 target）、mac80211 backports 取自 6.18.26、包管理器 opkg→apk、qualcommax 扩展 IPQ50xx/IPQ60xx 支持。**仍无 cmiot_ax18 官方镜像**（官方 qualcommax/ipq60xx 设备列表无此机型；原厂 256MB 内存是官方收录障碍，本机改 1GB 也改变不了官方支持面）。它的定位不变：LibWrt 的上游生态（LuCI + Packages feed），不是候选固件。

### 可借鉴

- **apk 镜像源持久化机制（P0）**：25.12 引入 `system.@imm_init[0].apk_mirror` 配置项，镜像源设置可跨 sysupgrade 保留，另有国内镜像（mirrors.vsean.net 等）。自编译应保留/启用这套机制——本机在国内网络下 apk 装包的速度与可用性直接受益，且不用每次升级后手改 distfeeds。
- **mac80211 backports 取新（P0，思路）**：内核停 6.12、无线栈用 6.18.26 backports，是「稳定内核 + 新无线」的正确解耦。LibWrt 25.12-nss 已继承此结构；自编译时要确认 ath11k 补丁集跟随 backports 版本，并特别核对 IPQ6018 无线固件版本避开 WLAN.HK 2.7.0.1 的上行 OFDMA/MU-MIMO 停发雷区（2.5.0.1 无此问题，见上一份报告第 9 节）。**无线固件版本比内核小版本重要**，这是选 ath11k 固件的第一检查项。
- **packages/luci feed 本体（P1，保持）**：插件生态的源头。LibWrt 已采用，自编译继续跟随其 25.12 分支即可，不要再叠第三方 feed 造成同名包冲突（googlewmb 的教训，见第 6 节）。
- **ASU（Attended Sysupgrade）思路**：官方 ASU 服务器曾因硬件故障停机数周——反面教材说明自编译应自备构建流水线而非依赖任何一家的在线定制服务（Kwrt 在线编译同理）。

### 不可取

- **当固件刷**：无本机镜像，硬移植 DTS/板级配置等于自己维护一个 fork，收益为零（LibWrt 已经做了这件事且带 NSS）。
- **无 NSS 的纯 CPU 转发**：官方栈在 IPQ6018 上转发全走 CPU，PPE offload 只在 OpenWrt snapshot、未进 25.12 发布版。对本机是性能降级。

来源：https://t.me/s/ctcgfw_project_openwrt?after=58 ；https://downloads.immortalwrt.org/releases/25.12-SNAPSHOT/targets/qualcommax/ipq60xx/kmods/6.12.84-1-6f890802eaff7c9b13ea5a148e6d0e9d/ ；https://openwrt.org/unsupported/nss_acceleration

## 4. QWRT（QSDK 4.4 闭源）

状态复核：本机 R23.10.1（2023-10，恩山发布）仍是公开渠道最新，AX18 机型无新版公开包；QWRT/iStoreOS 闭源线在其他机型（如京东云 AX1800 Pro）仍有更新但内核仍是 4.4.60。Lean 的 LEDE 另有 QSDK 12.4 移植 6.1 内核的 IPQ60xx 开源线（含 ZN-M2/CMIOT AX18 支持），那是另一条自编译路线，不等于 QWRT 闭源包。

### 可借鉴

- **仅作对照组，不借代码**：qcawifi 闭源驱动 + 厂商 NSS 全栈的无线调校（2.4G 弱信号、OFDMA/MU-MIMO 调度、功放与板级校准利用）是 ath11k 方案的追赶目标。用途是验收标准：自编译固件刷机后，拿 QWRT 时期的覆盖/漫游体验做 A/B 对照，差距出现在哪一频段、哪种场景，决定要不要调 ath11k 参数（如发射功率、信道、AQL 实验）。
- **NSS pbuf 按 RAM 分档的思路**：QSDK 的 qca-nss-pbuf 初始化脚本按板型与可用 RAM 设置 NSS sysctl（n2hcfg 等），社区 NSS 构建已移植此做法。本机 1GB 应确认走大内存档参数，而不是 256MB 原厂档——这是自编译时值得逐项核对的调优（同理 ath11k 内存档位）。
- **扩容分区/UBI 布局的原生搭配**：QWRT 与扩容 U-Boot、96MB rootfs 本就是一套，factory.ubi 的布局约定自编译必须兼容，不要自创分区。

### 不可取

- **任何闭源组件移植**：qcawifi 绑死 4.4 内核，移植到 6.12 不可能也不合法合规；别在这上面花时间。
- **留在 QWRT 当主力**：内核 4.4、无 fw4/nftables 现代生态、插件与安全更新冻结、OpenClash 靠旧包硬撑。无线调校再好，维护性已不合格（上一份报告结论不变）。
- **非公开渠道的「新版 QWRT」**：付费群/网盘包无法审计，作为全屋主力路由的系统不可接受。

来源：https://www.right.com.cn/forum/forum.php?mod=viewthread&tid=8307469&extra=page%3D3&page=8 ；https://t.me/s/lean_update?before=481 ；https://forum.openwrt.org/t/qualcommax-nss-build/148529/989

## 5. Kwrt（kiddin9 / openwrt.ai）

状态复核：cmiot_ax18 有专用下载目录，2026-12-26 包 sysupgrade 44.0MiB / factory 45.8MiB，更新勤；仓库默认分支 25.12，基于官方 openwrt-25.12，自建插件仓库 dl.openwrt.ai 号称收录三方插件 1000+、日更，支持在线定制编译。同平台实测（小米 AX1800，256MB，Kwrt 25.12 / 内核 6.12.116 / ath11k 6.18.55 / NSS+ECM）：无线固件 WLAN.HK 2.12 预留 85MB、NSS 再占 16MB，256MB 机上无线起不来、约 20 分钟卡死重启；且该版**仍用 opkg + Kwrt 自有源**（与 25.12 的 apk 方向相悖）。本机 1GB 不受内存问题影响，但其余问题与内存无关。

### 可借鉴

- **「纯净基底 + 在线选装」模式（P0，模式）**：固件默认只含基础上网功能，插件按需选装/定制编译。对自编译的启发是配置分层：基底固件只编必需件（NSS、ath11k、OpenClash 及其依赖、tun/inet-diag 等 kmod），其余插件走同批 apk/kmod 归档按需装。镜像越小、变量越少，排障越容易——与 googlewmb 全家桶正好相反，后者是反面教材。
- **同批 kmod 源（P0，模式）**：Kwrt 能给自己的固件提供可装的 kmod 源，这是它少数真优点。自编译应复刻：固件与 kmod 归档同批产出、版本号绑定，彻底解决「装不上 kmod」的老问题（与第 1 节 VIKINGYFY 下游的 kmod 归档是同一件事，两处互证）。
- **旁路由一键配置等易用性功能**：与本机主路由用途无关，不借。

### 不可取

- **软件源本身**：其 op-packages 明确要求删除 opkg 的 `option check_signature` 才能用——关签名校验装包，在主力路由上不可接受。且有实证的同步质量问题：从 ImmortalWrt 同步包时只强行更新版本号、不处理 Makefile 变化，导致 UA2F 段错误（上游作者已定位）。1000+ 插件的代价是审计真空。
- **WLAN.HK 2.12 无线固件 + 85MB 预留**：内存预留激进且该固件线在本平台的稳定性口碑未建立；本机应选已验证的固件版本（避 2.7 雷区、慎用 2.12），不要因为「新」就换。
- **opkg 逆行**：25.12 生态已全面 apk，Kwrt 还停在 opkg + 自有源，插件与 OpenClash 的 apk 包都要绕路。
- **全自动构建的稳定性抽奖**：第三方对比亦指出其偶发插件冲突/Bug（修复快，但主力路由不该当测试机）。在线编译需登录、免费账户有限制，自备流水线后这条更没价值。

来源：https://dl.openwrt.ai/firmware/qualcommax-ipq60xx/cmiot_ax18/ ；https://github.com/kiddin9/Kwrt ；https://github.com/kiddin9/op-packages ；https://www.getpicion.com/archives/6107 ；https://github.com/zxilly/ua2f/issues/152

## 6. googlewmb / qca-all-in-one

状态复核：2026-09-07 建仓，6 stars / 6 forks，**0 Release**（仅 tags/Actions），复核仍如此。双源码线：LibWrt 25.12-nss 与 VIKINGYFY owrt（原生硬件流加速、暂时保留 NSS 编译）；支持 CMIOT AX18 等 18 款 IPQ60xx；全设备集成 Daede/Daed + BPF/XDP + NSS 全家桶，连接数宣称 655550，无线默认无密码或 12345678。作者自注 Daed 完整版占内存、对小内存不友好、更适合 x86。

### 可借鉴

- **eBPF/Daed 的内核配置清单（P0，清单）**：它把 dae 所需的内核项列全了——BPF、CGROUP_BPF、BPF Events、XDP、XDP Sockets、BPF Toolchain，配合 BTF。自编译时把这些编进内核（成本主要是体积，运行时零负担），将来想试 dae/daed 的 eBPF 透明代理时不用重编固件。**只借配置，不预装 dae**：dae 与 OpenClash 是二选一的代理栈，且 eBPF 代理与 NSS ECM 的流量路径需要实测共存（被 ECM 卸载的流不经过 eBPF 钩子，分流可能失效），没验证前不进主力。
- **插件选型参考（P1）**：NATMap + STUNTMAN + luci-app-natmapt（NAT 穿透/打洞，muink 维护）、ddns-go、lucky、smartdns/mosdns、OpenAppFilter、hd-idle、ramfree 等的取舍清单可作自编译选装菜单的参照——只看选型，每个包回上游原仓取。
- **多设备 .config 分离 + tests 目录**：配置按设备拆分、仓库带 tests，结构意识比多数整合包好；自编译单设备用不上多设备部分，但「配置与 DIY 脚本分离」的组织方式可学。

### 不可取

- **全家桶堆料**：PassWall + OpenClash + HomeProxy + Daed 四套代理栈同机、smartdns + mosdns 双 DNS——常驻冲突与排障地狱。主力路由只留一套代理（OpenClash）+ 一套 DNS 方案。
- **多 feed 同名包去重 hack**：同时挂 nas/nas_luci/jjm2473_apps/kenzo/small 等多个第三方 feed，靠 DIY 脚本处理重复包并「优先使用项目自定义源码」。同名包来源不可预测，升级即抽奖。Kwrt 的 UA2F 事故就是同类做法的下场。
- **连接数 655550**：conntrack 上限拉到 65 万对家用路由毫无意义，只放大内存占用与攻击面；按实际并发设（数万级足够）。
- **无 Release、无实测、无用户基数**：镜像体积与 cmiot_ax18 实刷报告均未核实到。在首选/次选源码上再叠一层个人整合，可信度只减不增。默认无 Wi-Fi 密码同第 1 节，一票否决。

来源：https://github.com/googlewmb/qca-all-in-one

---

## 7. 横向判断：三组互斥关系（决定自编译架构）

这是六家对比里最容易踩的坑——很多「优点」不能叠加：

1. **NSS ECM vs PPE flowtable**：有线数据面二选一。当前基线选 ECM（换来 Wi-Fi NSS offload + PPPoE/crypto 全卸载）；PPE 路线（VIKINGYFY）的 qca-ppe-qos、fullconenat-sonic、SQM/CAKE 硬件卸载在 ECM 模式下全部不生效。不要把 PPE 插件装进 NSS 固件充数。
2. **Wi-Fi NSS offload vs ath11k AQL**：AQL（airtime queue limits）是 mac80211/ath11k 的 CPU 路径队列管理，上游 v7 系列 2026-11-29 提出，实测负载下 p95 延迟可从数百 ms 压到十几 ms；但 Wi-Fi 流量被 NSS offload 时不经过 mac80211 队列，AQL 无从发力。AQL 的价值只在 PPE/CPU Wi-Fi 路线。主力（NSS）不加，实验分支（PPE）必加——且注意其 OpenWrt backport 需改 ath12k hunks 与 `num_tx_rings` 命名等适配，不是拿来即用。
3. **透明代理 vs 硬件卸载**：OpenClash/dae 的代理流量本身走 CPU，硬件加速只惠及直连流；全量 flow offloading 若绕过 TPROXY/Redirect/eBPF 钩子会导致分流失效。任何一家的新插件（尤其 dae、homeproxy、pbr、oaf 这类改流量路径的）进固件前，都要实测直连与代理两条路径，而不是看插件列表。

## 8. 落到自编译的借鉴清单（给后续单元的输入）

**P0 直接采用**
- [ ] 基线 LibWrt 25.12-nss + ImmortalWrt feed，跟随上游合并，不叠第三方 feed（ImmortalWrt 节）
- [ ] kmod 全量同批归档随固件发布，版本绑定（VIKINGYFY 下游 + Kwrt 模式互证）
- [ ] apk 镜像源持久化（imm_init apk_mirror）保留启用（ImmortalWrt 节）
- [ ] 内核编入 BPF/CGROUP_BPF/XDP/BTF（googlewmb 清单 + VIKINGYFY detached BTF），不预装 dae
- [ ] 纯净基底分层：必需件进固件，其余同批 apk 按需装（Kwrt 模式）
- [ ] 1GB 满血内存档：ath11k/NSS pbuf 按大内存参数核对，不抄 512M 档（breeze303/QWRT 节）
- [ ] 无线固件版本钉死已验证版，避 WLAN.HK 2.7.0.1、慎 2.12（ImmortalWrt/Kwrt 节）
- [ ] 默认密码/Wi-Fi 密码自设，杜绝无密码默认（VIKINGYFY/googlewmb 反面）

**P1 选装**
- [ ] luci-app-diskmanager、wolultra、aurora 主题（VIKINGYFY 选型，回上游取包）
- [ ] NATMap/STUNTMAN、ddns-go、smartdns 或 mosdns 二选一（googlewmb 选型）
- [ ] homeproxy（sing-box）作为第二代理栈备选，与 OpenClash 二选一常驻

**P2 实验分支（不进主力，单独 A/B）**
- [ ] PPE flowtable + qca-ppe-qos + fullconenat-sonic + AQL，对照 NSS 基线测 CPU/延迟/分流
- [ ] dae/daed eBPF 代理与 ECM 共存验证

**明确拒绝**
- Kwrt 软件源与关签名校验、WLAN.HK 2.12；googlewmb 全家桶与 655550 连接数、多 feed 去重；breeze303 过期包与 512M 档；VIKINGYFY 每日包作基线；QWRT 闭源组件与非公开包；ImmortalWrt 官方镜像硬刷。

## 未核实项

- VIKINGYFY owrt 在 cmiot_ax18 上的实机 Wi-Fi 吞吐/CPU（PPE 数据为官方 wiki 与同平台基准外推）；其 qca-ppe-qos/fullconenat-sonic 在 IPQ6018 上的实际效果无公开实测。
- googlewmb 实际镜像体积、cmiot_ax18 实刷报告（无 Release，无从核实）。
- Kwrt 2026-12-26 包的无线固件版本是否仍为 WLAN.HK 2.12（2.12 数据来自 2026-12-01 的 AX1800 实测包）。
- AQL 补丁与 NSS Wi-Fi offload 共存时的确切行为（上文互斥判断基于数据面路径推导，无同机实测）。
- QWRT 是否有 AX18 非公开新版（付费群等），无法核实；公开渠道最新仍为 R23.10.1。
