# 单元5：ath11k Wi-Fi 固件版本（IPQ6018 / CMIOT AX18）

> 核实日期：2027-01-01。标注规则：【已核实】= 有一手来源（上游 commit / lore 补丁 / Makefile 原文）；【二手】= DeepWiki/论坛转述；【未验证】= 搜索未找到一手证据，云编译前必须在源码树里实查。
> 设备背景：CMIOT AX18，SoC 为 IPQ6000（IPQ6018 家族，CPU 降频版，Wi-Fi 子系统同为 2x2+2x2 802.11ax，ath11k 固件走 IPQ6018 路径），RAM 已改 1GB。

## 结论先行

1. **上游 OpenWrt 官方带的是 `WLAN.HK.2.5.0.1-03982`，不是 2.7.0.1。** 包名 `ath11k-firmware-ipq6018`，版本串 `2024.10.14~15f05012-r1`。这是目前唯一“干净”的公开版本：2026-11/12 的两枚 ath-next 补丁实测它不受 2.7.0.1 两个 bug 影响。【已核实】
2. **2.7.0.1-02409（linux-firmware 里的版本）有两个实测 bug**：UL-OFDMA/MU-MIMO 触发帧无应答时整机停发 0.6–0.9s（含 beacon）；`WMI_SCAN_PROB_REQ_OUI` 导致 AP vdev 删除时 q6 assert、Wi-Fi reload 掉线。都有驱动侧 workaround 补丁（2026-11-29 / 12-03 提交 ath-next），但是否已合入、LibWrt 6.12 内核 backports 是否带，【未验证】。
3. **2.12-01368 是 QSDK 12.5 泄漏/流传版**，qosmio 的 openwrt-ipq 曾切换到它（`testing/2.12/` 路径，源换成 qosmio 自己的 upstream-wifi-fw fork）。社区反馈 IPQ6018 上比公开版稳定，但**非官方发布、许可与再分发状态存疑**，且与 NSS 固件版本配对关系【未验证】。不建议作为默认，只作对照实验。
4. **LibWrt / laipeng668 实际带哪个版本：【未验证】。** 搜索只能确认 laipeng668 的 IPQ60XX 构建（源码 `laipeng668/openwrt-6.x`，分支 `25.12-nss`，内核 6.12.121）包含 `cmiot_ax18` 镜像、默认启用 `ath11k-firmware-ipq6018`（隐式依赖）；其 `package/firmware/ath11k-firmware/Makefile` 是否改过 blob 版本，公开索引里查不到。**云编译第一步必须实查该文件 + 刷机后看 dmesg 的 `firmware version` 行**（方法见 §4）。另注意 VIKINGYFY 的配置里出现 `ath11k-firmware-ipq6018-ddwrt` 包名，说明部分 NSS 树带 dd-wrt 来源的变体包——LibWrt 是否有此包、默认选哪个，【未验证】。
5. **板级数据 `ipq-wifi-cmiot_ax18` 只存在于 LibWrt 系 fork，上游 OpenWrt 没有。** 上游 `package/firmware/ipq-wifi/Makefile`（2026-11-16 版）的 ALLWIFIBOARDS 列表里无 `cmiot_ax18`（有 `qihoo_360v6`、`glinet_gl-ax1800` 等）。所以脱离 LibWrt 树自编译时，必须把该包/board 文件一并带走，否则 board-2.bin 缺失/不匹配。【已核实】
6. **内存模式：多机型合一构建默认 512M profile，你的 1GB 改机应改 1G。** breeze303 的 LibWrt Wi-Fi 版配置写死 `CONFIG_ATH11K_MEM_PROFILE_512M=y` + `CONFIG_IPQ_MEM_PROFILE_512=y`（为兼容 512MB 机型群）。laipeng668 的 IPQ60XX.config 是否同样写死【未验证】，需实查。单机型自编译时改 1G 并同步 NSS pbuf profile。
7. **AQL 补丁与 NSS Wi-Fi 卸载是二选一，不是叠加。** AQL（airtime queue limits）解决的是 ath11k 走 mac80211 软件队列时的 bufferbloat；开 NSS Wi-Fi offload 后队列在 NSS/固件侧，AQL 不生效。LibWrt 的卖点正是全功能 NSS（含 2.4G/5G Wi-Fi offload），默认路线下**不要**再叠 AQL 补丁系列（还会与 NSS 的 mac80211 改动冲突，冲突程度【未验证】）。只有决定放弃 NSS Wi-Fi、走纯 ath11k 时才考虑 AQL v7 + TX flow control。

---

## 1. 版本谱系（IPQ6018，hw1.0）

| 版本 | 来源 | 状态 |
|---|---|---|
| 2.4.0.1-01746 | 早期公开版 | mesh 一开 rproc 立即崩，已淘汰【已核实，commit message】 |
| **2.5.0.1-03982-QCAHKSWPL_SILICONZ-3** | CodeLinaro ath11k-firmware 仓，2024-10-14 快照 `15f05012` | **上游 OpenWrt 现行版**；2024-03 引入时备注“更稳定、含 mesh”；2026-11 实测不受 2.7 两个 bug 影响【已核实】 |
| 2.6.0.1 / 2.7.0.1-01744 / 2.7.0.1-02409 | quic/upstream-wifi-fw、linux-firmware | 兼容性回归史：IPQ8074 当年因 2.6/2.7 回归被迫等 2.9.0.1；IPQ6018 的 2.7.0.1-02409 有 §2 两 bug【已核实】。注：2.7.0.1-01744 标注 multi-PD，被某 IPQ5018 NSS 构建与 NSS 12.2/12.5 配对使用【二手，论坛】——说明 NSS 场景下有人用 2.7 系，与 2.5.0.1 的配对关系【未验证】 |
| 2.9.0.1-02146 | CodeLinaro | 只有 IPQ8074/QCN9074 有，**IPQ6018 无此版**（2024-10 commit 明说 “still nothing new for IPQ6018”）【已核实】 |
| 2.12-01368 / 2.12-01460 | QSDK 12.5 流传版 | qosmio 树曾切 01368（`testing/2.12/`）；01460 在 IPQ8074 上被 2026 年多枚补丁用作测试固件。IPQ6018 版 01460 是否存在【未验证】。非官方渠道，慎用 |

关键点：**版本号大 ≠ 官方新**。IPQ6018 的官方公开线停在 2.5.0.1-03982（OpenWrt）/ 2.7.0.1-02409（linux-firmware）两条；2.12 是 QSDK 内部线流出。

## 2. 2.7.0.1-02409 的两个 bug（2026-11/12 实测，Arista C-200/W-318，IPQ6018）

### 2.1 UL-OFDMA 停发
- 现象：AP 发 Basic trigger 要求 station 上行、station 不应答后，AP 停发 0.6–0.9s，beacon 也停。Intel BE200 客户端、5GHz、2 空间流 HE-MCS6 的 trigger 触发；1 流 trigger 被应答、无停顿。8 分钟 43 次 ≥250ms 间隙。
- 驱动无法从上层关闭：UL-OFDMA/UL-MU-MIMO 在 `WMI_VDEV_PARAM_SET_HEMU_MODE` 里对除 mesh 外所有 vdev 无条件开启。
- Workaround 补丁：`wifi: ath11k: don't enable uplink OFDMA or MU-MIMO on IPQ6018 APs`（2026-12-04，ath-next）——AP vdev 上关 UL-OFDMA+UL-MU-MIMO，station 回退 EDCA，仍保持 HE。实测触发帧与间隙全消失，上行 407→489 Mbit/s。
- 对照：IPQ8074（2.9.0.1-02146）、QCN9074 无此问题，故 flag 只加 IPQ6018。

### 2.2 Probe Request OUI assert
- 现象：另一 radio 启动期间存在的 AP vdev 被删除时 q6 fatal assert（PC 固定 0x4acdd5cc），恢复时再 assert。每次 Wi-Fi reload 都做这两个动作 → reload 可把 radio 打掉。W-318 上 11 次 teardown 挂 8 次（自带 board data 与高通 board data 都挂）。
- 根因：驱动每 radio 启动发送的 `WMI_SCAN_PROB_REQ_OUI`。2.5.0.1-03982 接受该命令无问题。
- Workaround 补丁：`wifi: ath11k: don't send the probe request OUI to IPQ6018`（2026-11-29，ath-next），同时不广播随机 MAC 扫描能力。

### 2.3 对本机的含义
- 若最终固件是 2.5.0.1-03982：两 bug 都不沾，不需要这两枚补丁（打了也无害，但 UL-OFDMA 补丁会白白关掉上行 OFDMA——**2.5 上不要打 UL 补丁**，除非实测有停顿）。
- 若是 2.7.0.1 / 2.12：两枚补丁都应带上（2.12 是否含此 bug【未验证】，补丁作者亦在问高通“后续版本是否已修”，无答复记录）。
- 两枚补丁在 ath-next 上仅 compile-tested，实测是在 backports 7.2 + 内核 6.18；移植到 LibWrt 的 6.12 backports 需自行适配【未验证工作量】。

## 3. 包名与文件布局

- 固件包：`ath11k-firmware-ipq6018`（`package/firmware/ath11k-firmware/Makefile`，`Package/ath11k-firmware-ipq6018/install` 把 blob 装到 `/lib/firmware/IPQ6018/`；注意新版路径是 `ath11k/IPQ6018/hw1.0/` 风格与旧版 `/lib/firmware/IPQ6018/` 并存，取决于树的年代，实查为准）。
- 变体包：`ath11k-firmware-ipq6018-ddwrt` 出现在 VIKINGYFY OpenWRT-CI 的 IPQ60XX-WIFI-NO 配置禁用列表里【已核实存在此包名】，其 blob 版本与来源【未验证】。云编译时确认 .config 里到底选了哪个、两者是否 CONFLICTS。
- 驱动包：`kmod-ath11k`、`kmod-ath11k-ahb`（IPQ6018 集成 radio 走 AHB；AX18 无 PCIe radio，`kmod-ath11k-pci` 不需要，多机型合一构建会带上）。
- 板级包：`ipq-wifi-cmiot_ax18`（见 §5）。
- NSS 相关：`kmod-nss-wifi-drv` 等（LibWrt 全功能 NSS 路线）；与 ath11k 固件的配对见 §6。

## 4. 如何固定 / 降级到 2.5.0.1-03982

### 4.1 先查现状（刷机后或解包镜像）
```sh
dmesg | grep -iE 'ath11k|firmware version|WLAN\.HK'
ls -l /lib/firmware/IPQ6018/ /lib/firmware/ath11k/IPQ6018/hw1.0/ 2>/dev/null
apk list --installed 2>/dev/null | grep -E 'ath11k|ipq-wifi'   # 或 opkg list-installed
```
dmesg 里 `ath11k c000000.wifi: firmware version ... WLAN.HK.x.x.x-xxxxx` 一行即实锤版本。**这一步是判定 LibWrt/laipeng668 带哪版的唯一可靠方法**，不要靠配置猜。

### 4.2 源码树里固定（云编译正道）
在 `package/firmware/ath11k-firmware/Makefile` 核对三处，目标是上游现行组合：
- `PKG_SOURCE_DATE:=2024-10-14`、`PKG_SOURCE_VERSION:=15f050122da5ef5bef2cc8c7c19dfb7f98060a49`（CodeLinaro ath11k-firmware 仓）
- install 段指向 `IPQ6018/hw1.0/2.5.0.1/WLAN.HK.2.5.0.1-03982-QCAHKSWPL_SILICONZ-3/*`
若 LibWrt 树改了源 URL（如 qosmio fork / ddwrt 源）或路径（如 `testing/2.12/...`），把这三处改回上游值即可降级；同时检查是否有 `ath11k-firmware-ipq6018-ddwrt` 被选中，有则取消、只留标准包。改完在 .config 里确认 `CONFIG_PACKAGE_ath11k-firmware-ipq6018=y` 且 ddwrt 变体未选。

### 4.3 运行时替换（临时验证，不推荐长期）
把目标版本 blob 目录下的文件 scp 覆盖到路由器固件目录后重启（GL.iNet 论坛有此做法记录【二手】）。缺点：sysupgrade 后丢失、与包管理脱节、board-2.bin 不要动。仅用于 A/B 对比 2.5 vs 2.7/2.12 的停顿/assert 现象。

### 4.4 不要做的事
- 不要只换单个文件（如只换 firmware-2.bin 不换 m3.bin 等）：整目录同版本替换。
- 不要把 IPQ8074 的 2.9/2.12 blob 往 IPQ6018 目录塞：同名不同芯。
- 降级后若 NSS Wi-Fi 卸载异常，先怀疑 NSS 固件与 WLAN 固件配对（§6），不要立刻判定 2.5 不行。

## 5. 板级数据 ipq-wifi-cmiot_ax18

- 机制：`package/firmware/ipq-wifi` 从 OpenWrt 的 `firmware/qca-wireless` 仓拉 board 文件，`board-<devicename>.ipq6018` 安装为 `/lib/firmware/ath11k/IPQ6018/hw1.0/board-2.bin`，覆盖 ath11k-firmware 包自带的通用 board-2.bin。board-2.bin 内含 variant 字符串（`bus=ahb,qmi-chip-id=0,qmi-board-id=255,variant=<...>`）与 RF 校准/功率表，驱动按 variant 匹配。
- **上游无 cmiot_ax18**：2026-11-16 版上游 Makefile 的 ALLWIFIBOARDS 无此条目【已核实】。`ipq-wifi-cmiot_ax18` 是 LibWrt 系 fork 自加的（breeze303 配置里 Wi-Fi 版隐式启用、NoWiFi 版显式禁用【二手】；另有社区 config 把它写在 `CONFIG_TARGET_DEVICE_PACKAGES_..._cmiot_ax18="ipq-wifi-cmiot_ax18"`【已核实】）。
- 风险点【未验证】：该 board 文件的来源（原厂提取？借用同板型？）、variant 字符串、与 2.5.0.1-03982 的兼容性，均无公开一手记录。云编译时必须：①确认包被选中且只选这一个 ipq-wifi-*；②刷机后看 dmesg 有无 `failed to fetch board data` / 校准相关报错；③实测 2.4G/5G 发射功率与速率是否正常（board 数据错会表现为功率异常/速率封顶而非直接报错）。
- 备份建议：从当前能用的 LibWrt 镜像里把 `/lib/firmware/ath11k/IPQ6018/hw1.0/board-2.bin` 提取存档，作为自编译时的兜底文件（放 `files/` overlay 亦可，但注意与 ipq-wifi 包的 install-overlay 冲突，二选一）。

## 6. 与 NSS 固件的配对（重要，未验证区）

- LibWrt 定位是全功能 NSS：IPQ60XX 的 2.4G/5G Wi-Fi 均 NSS offload【已核实，项目 README】。NSS 固件版本（11.4 / 12.2 / 12.5）与 WLAN.HK 版本在 QSDK 里是同 release 出的，Wi-Fi offload 时两者直连对话；论坛有明确提醒：NSS 11.4 属旧 release，可能要求与现行不同的 ath11k 固件【二手】。
- 因此“降到 2.5.0.1-03982”在纯 ath11k 路线是干净解，在 NSS offload 路线是否与 LibWrt 所带 NSS 固件（laipeng668 旧配置为 12.2【二手】，现行【未验证】）配对良好，**没有公开实测记录**。判定方法：刷机后看 NSS Wi-Fi 是否正常卸载（`nss` 统计 / CPU 占用）、reload 是否 assert、长稳测试。
- 决策建议：先实查 LibWrt 现带组合（WLAN.HK 版本 + NSS 版本 + dmesg），若现组合 Wi-Fi 稳定，不要为“降级到干净版”去动它；只有出现 §2 症状（停顿/reload 掉线）或确认带的是 2.7.0.1 且无 workaround 补丁时，才动固件版本，且一次只改一个变量。

## 7. AQL 补丁

- 是什么：ath11k 默认不声明 `NL80211_EXT_FEATURE_AQL` / `AIRTIME_FAIRNESS`，饱和下载时帧全堆硬件 TX ring、无 AQM，bufferbloat 严重。AQL 系列（Julius Bairaktaris，v7，2026-11-28，ath-next）+ TX flow control 前置系列给驱动加 airtime 队列上限与 TXQ 调度。IPQ8074 实测：VHT MCS0 场景 RTT 587→44ms 量级，吞吐基本不降【已核实，lore 数据】。
- OpenWrt 侧状态：PR #26075（替代 #25981）；往 25.12.6 backport 需改 971（去 ath12k hunk）、972/973/9731/981 的 `hal_params->num_tx_rings`→`max_tx_ring`，另需 mac80211 014/015【二手，论坛实测帖】。补丁编号段 970–98x，落在 `package/kernel/mac80211/patches/ath11k/`。
- 与本机的关系：**NSS Wi-Fi offload 开启时 AQL 无意义**（队列不在 mac80211）。Julius 的 Qualcommax NSS Builder 明确把两条路线做成两个 flavour：`ppe-nss`（NSS 固件跑 Wi-Fi）vs `ppe-wifi-offload`（CPU + ath11k + AQL）【已核实】。LibWrt 是前者路线。
- 结论：默认不打 AQL。若将来决定关 NSS Wi-Fi 换低延迟（或 NSS Wi-Fi 在 AX18 上实测不稳），再整套引入 AQL v7 + flow control，并预期与 LibWrt 的 NSS mac80211 改动有冲突需手工解【冲突程度未验证】。注意 AQL 实测数据全在 IPQ8074（2.9.0.1-02146），IPQ6018 + 2.5.0.1 上的效果【未验证】。

## 8. 内存模式（1GB 改机）

- 选项：`CONFIG_ATH11K_MEM_PROFILE_1G` / `_512M` / `_256M`（choice，默认 1G；qosmio 树已做按机型自动选：512M 机型清单、256M 机型清单写死在 mac80211 包 Kconfig 里）【已核实】。配套还有 NSS 侧 `CONFIG_IPQ_MEM_PROFILE_512` / `CONFIG_KERNEL_IPQ_MEM_PROFILE` 与运行时 pbuf profile（`uci set pbuf.opt.memory_profile=...`，旧式；新树有 `nss.general.mem_profile`【二手】）。
- 现状：LibWrt 系多机型合一 Wi-Fi 构建为兼容 512MB 机型群，写死 512M（breeze303 配置【二手】）。laipeng668 IPQ60XX 合一构建大概率同样【未验证，实查 IPQ60XX.config】。
- 对你的 1GB AX18：单机型自编译时改 `ATH11K_MEM_PROFILE_1G=y` 并同步 IPQ/NSS mem profile 到 1G/high，收益是更大的 peer/队列上限与 NSS pbuf 池；512M profile 在 1GB 机器上能跑、只是上限被压低，不会崩。改 profile 属于“一次一变量”范畴，不要与固件版本变更同刷。
- 验证：dmesg 搜 `memory profile` 行确认生效档位。

## 9. 云编译检查清单（本单元交付物）

1. 实查源码 `package/firmware/ath11k-firmware/Makefile`：源 URL、PKG_SOURCE_VERSION、install 路径 → 判定 WLAN.HK 版本；记录在构建日志。
2. .config 确认：`ath11k-firmware-ipq6018=y`、`ath11k-firmware-ipq6018-ddwrt` 未选（若存在）、`ipq-wifi-cmiot_ax18=y` 且无其他 ipq-wifi-*、`kmod-ath11k-ahb=y`。
3. .config 确认 mem profile 档位（512M 还是 1G），与预期一致再编。
4. 刷机后第一时间抓：`dmesg | grep -iE 'ath11k|WLAN|memory profile|nss.*version'`，存档为该镜像的版本实锤。
5. Wi-Fi reload 测试（`wifi reload` 数次）+ 长 ping 看有无 0.6–0.9s 停顿 → 判定是否沾 §2 bug。
6. 若带 2.7.0.1 且无 workaround：优先降 2.5.0.1-03982（§4.2），其次移植两枚 workaround 补丁；不要两者同时上。

## 来源

- UL-OFDMA 补丁：https://lore.kernel.org/lkml/20261203-ath11k-ipq6018-ap-ul-mu-v1-1-5099c997afd5@gmail.com/T/
- Probe OUI 补丁：https://lore.kernel.org/all/20261129-b4-ath11k-ipq6018-prob-req-oui-v1-1-95dd9cb03a7b@gmail.com/
- 上游 ath11k-firmware 更新（IPQ6018 停在 2.5.0.1-03982、8074 升 2.9.0.1-02146）：https://git.openwrt.org/openwrt/staging/ansuel/commit/?id=172ccf73811eb5aa3177d274952c3f2a19890fe5
- qosmio 切 2.12-01368：https://github.com/qosmio/openwrt-ipq/commit/3db3c3cda33aaa2164c9a791e53cce14eea230b8
- 2.12 来源讨论（QSDK 12.5）：https://lore.kernel.org/all/CA+HBbNEOSMFWiRYxQwaH2DMEYuvccCG+Prt3R7dE2acfqpYJZA@mail.gmail.com/
- ipq-wifi Makefile（上游无 cmiot_ax18）：https://git.openwrt.org/openwrt/openwrt/tree/?path=package/firmware/ipq-wifi/Makefile
- laipeng668 IPQ60XX 发布（源码/分支/内核/cmiot_ax18 镜像）：https://github.com/laipeng668/openwrt-ci-roc/releases/tag/IPQ60XX
- VIKINGYFY 配置含 ddwrt 变体包名：https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Config/IPQ60XX-WIFI-NO.txt
- breeze303 LibWrt Wi-Fi/NoWiFi 配置（512M profile、ipq-wifi-cmiot_ax18）：https://deepwiki.com/breeze303/openwrt-ci/4.3-wifi-vs-nowifi-configurations （二手）
- AQL v7 系列：https://lore.kernel.org/lkml/20261128234039.2255455-1-julius@bairaktaris.de/T/
- AQL backport 实测帖：https://forum.openwrt.org/t/ath11k-aql-v7-tx-flow-control-backport-on-ipq8174-linksys-mx4200/256074
- NSS vs AQL 两 flavour：https://github.com/JuliusBairaktaris/Qualcommax_NSS_Builder
- mem profile 自动选择：https://github.com/qosmio/openwrt-ipq/commit/6b5edec07c59edac52ea37622fd27aa9da9221c9
- OpenWrt 25.12 包版本串：https://mirrors.hit.edu.cn/openwrt/releases/packages-25.12/arm_arm926ej-s/base/
