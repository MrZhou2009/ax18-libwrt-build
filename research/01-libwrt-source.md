# 单元1：LibWrt / laipeng668 源码与 .config 复现

> 设备：CMIOT AX18，IPQ6018（IPQ60XX），RAM 改 1GB，rootfs 分区 96.5MB（用户提供，未在本单元复测）。
> 现状：LibWrt 25.12，kernel 6.12.122，缺 `kmod-tun` / `kmod-inet-diag`（用户提供）。
> 调研日期：2027-01-01。标注规则：**[已核实]** = 有下文来源直接支撑；**[未验证]** = 搜索未拿到一手证据、或证据已过期，落地前必须在克隆后的源码/CI 仓库里实查，不得当事实用。

## 结论先行

1. **复现现固件走 laipeng668 这条线，不要直接拿上游 LiBwrt/LibWrt 裸编。** 当前 `laipeng668/openwrt-ci-roc` 的 IPQ60XX Release 页面写明：源码 `https://github.com/laipeng668/openwrt-6.x.git`、分支 `25.12-nss`、内核 **6.12.122**、默认地址 192.168.2.1、无密码、主源码最后更新 2026-12-30「Refresh Patches」hash `bbea0b0ed8091a0f7e5acea0804b44c3509a116d`，且包选择「具体详见 IPQ60XX.config 和 General.config」**[已核实，来源 1]**。内核版本与用户现机 6.12.122 一致——这是目前能对上的最强证据，但**用户现机是否正是该 Release 的产物，未验证**（需对现机 `/etc/openwrt_release`、manifest 与 Release 资产比对）。
2. **上游是 `LiBwrt/LibWrt`，默认分支 `25.12-nss`**，README 给的克隆命令为 `git clone -b 25.12-nss --depth 1 --single-branch https://github.com/LiBwrt/LibWrt.git libwrt` **[已核实，来源 2/3]**。laipeng668 名下另有 `LibWrt` 仓库，标注 Forked from LiBwrt/LibWrt **[已核实，来源 4]**。即三层关系：LiBwrt/LibWrt（上游）→ laipeng668 的 fork（`openwrt-6.x` / `LibWrt`）→ `openwrt-ci-roc`（云编译 CI + configs）。**[未验证]** `laipeng668/openwrt-6.x` 的 `25.12-nss` 分支与 `LiBwrt/LibWrt` 的 `25.12-nss` 分支差异有多大（补丁、默认包、主题 Aurora、默认 IP 192.168.2.1 等显然是 laipeng 侧改动，上游 README 写默认 192.168.1.1 **[来源 2]**）。
3. **`kmod-tun` / `kmod-inet-diag` 不需要任何额外 feed**，它们是源码树内内核包，在 seed `.config` 里加两行 `CONFIG_PACKAGE_kmod-tun=y`、`CONFIG_PACKAGE_kmod-inet-diag=y` 再 `make defconfig` 即可烘进镜像 **[符号写法已核实，来源 5/6]**。现固件缺它们，最可能就是 IPQ60XX.config/General.config 没选（**[未验证]**：未拿到当前两份 config 全文逐行核对）；而事后 apk 装不上是 kmod 与运行内核 vermagic/hash 必须精确匹配的通例 **[来源 7]**，所以必须云编译时烘入，且用 `=y`（进 rootfs），不要用 `=m`（只出 apk 包、不进镜像）。
4. **OpenClash 优先试 ImmortalWrt luci feed 自带的那份**（LibWrt 本就用 ImmortalWrt 的 LuCI/Packages **[来源 2]**，且有第三方称 ImmortalWrt feed 已含 `luci-app-openclash` **[来源 7，未验证到一手 Makefile]**）；若 feed 里没有，再加 `src-git openclash https://github.com/vernesong/OpenClash.git` feed（多家构建脚本的通行写法 **[来源 8/9]**）或按官方 README 把 `luci-app-openclash/` 目录拷进 `package/` **[来源 10]**。三选一，避免同名包冲突。

---

## 1. 仓库结构

### 1.1 LiBwrt/LibWrt（上游源码）

- 定位：面向高通 IPQ 系列的 OpenWrt 源码仓库，融合 JiaY-shi 与 qosmio 的 NSS 支持代码，LuCI 与 Packages 取自 ImmortalWrt **[已核实，来源 2/3]**。
- 支持矩阵：IPQ807X、IPQ60XX 的 NSS 及 2.4G/5G WiFi NSS Offload 均为 ✅；IPQ50XX 全部 ❌ **[已核实，来源 2]**。
- 分支/版本：默认分支 `25.12-nss`；Release 有 v25.12.0 / v25.12.1 / v25.12.2，另有索引站记录 2026-12-30 的 25.12.3 **[来源 3，第三方索引，未在 GitHub Release 页一手核实]**。
- 本地编译要求（README）：勿用 root 编译；至少 4GB RAM、25GB 磁盘；推荐 Ubuntu 22.04 LTS 或 Debian 11；产物在 `bin/targets/` **[来源 2/3]**。
- README 推荐的云编译项目含 `laipeng668/openwrt-ci-roc`（另有 breeze303/openwrt-ci、ZqinKing/wrt_release、VIKINGYFY/OpenWRT-CI）**[已核实，来源 2]**。
- **[未验证]** 上游当前默认 root 密码（搜索结果一处空白、一处衍生构建写 `password`、旧 openwrt-6.x README 写 `password`，互相不一致，不采信）；上游当前 `feeds.conf.default` 的分支钉版（见 §2）。

### 1.2 laipeng668/openwrt-6.x（实际编译源码）

- 当前 IPQ60XX Release 指定的源码就是它，分支 `25.12-nss` **[已核实，来源 1]**。
- 注意历史命名混乱：旧资料里 LiBwrt 侧源码仓叫 `openwrt-6.x`，分支有 `kernel-6.12`、`k6.12-nss` 等旧名，README 克隆地址还出现过 `LiBwrt-op/openwrt-6.x.git` **[来源 11/12]**。**这些是旧名，不要照抄**；以来源 1 的当前 Release 说明为准：`laipeng668/openwrt-6.x.git` + `25.12-nss`。
- **[未验证]** 该仓根目录结构与上游 LibWrt 的 diff；`target/linux/qualcommax/image/ipq60xx.mk` 中 cmiot_ax18 的完整定义（见 §4）。

### 1.3 laipeng668/openwrt-ci-roc（CI + 配置）

- 仓库简介：「京东云（亚瑟&雅典娜&太乙）路由器满血NSS云编译，新增IPQ60XX、IPQ807X与x86-64机型！」**[已核实，来源 4]**。
- 当前 IPQ60XX 固件自述：全功能 NSS、6.12 内核、默认主题 Aurora、在 ImmortalWrt 基础上加 cpufreq、ddns、upnp、wol、samba4、vlmcsd、autoreboot、uhttpd、frps、frpc、diskman、hd-idle、acme、wireguard、watchcat、3cat、passwall 等，细节看 `IPQ60XX.config` 和 `General.config` **[已核实，来源 1]**。注意：**自述清单里没有 OpenClash**，与用户现机需手动装 OpenClash 的现状吻合。
- Release 资产含 `IPQ60XX.config`（完整 .config，约 334KB 量级）、`IPQ60XX.config.buildinfo`、`IPQ60XX.manifest`、`IPQ60XX.Packages.tar.gz` 及各机型镜像，其中含 `libwrt-qualcommax-ipq60xx-cmiot_ax18-squashfs-factory.ubi` 与 `...-cmiot_ax18-squashfs-sysupgrade.bin` **[来源 13，2026-12-10 那版的抓取；当前版资产清单未逐项核实]**。
- **[未验证 / 已过期]** DeepWiki 对该仓的解析（2025-05-16 发布）描述的是旧结构：`configs/Arthur&Athena.config`、`configs/Taiyi.config`、workflow 用 `LiBwrt/openwrt-6.x.git` 的 `kernel-6.12` 分支、自定义脚本 `Roc-script.sh` **[来源 14]**。当前已有 IPQ60XX.config/General.config 与 25.12-nss 分支，**旧结构仅作参考，workflow 文件名、config 拼接顺序（General 与 IPQ60XX 谁覆盖谁）、Roc-script.sh 现行内容都必须克隆后实查**。
- 一个 fork（Zhe28/openwrt-ci-roc）的 `configs/IPQ60XX.config` 可作格式样本：`CONFIG_TARGET_qualcommax=y`、`CONFIG_TARGET_qualcommax_ipq60xx=y`、`CONFIG_TARGET_MULTI_PROFILE=y`、每机型一行 `CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_<机型>=y`，注释明确机型名须与上游 `target/linux/qualcommax/image/ipq60xx.mk` 的 TARGET_DEVICES 完全一致 **[已核实其格式，来源 15；但该 fork 已精简为单机型且加了 nginx 等私货，内容不可照抄]**。

## 2. feeds

DeepWiki 对 LiBwrt/openwrt-6.x 的解析给出的 `feeds.conf.default` 为 **[来源 16，解析时间较旧，分支钉版未验证]**：

```
src-git packages https://github.com/immortalwrt/packages.git
src-git luci https://github.com/immortalwrt/luci.git
src-git routing https://git.openwrt.org/feed/routing.git
src-git telephony https://git.openwrt.org/feed/telephony.git
src-git video https://github.com/openwrt/video.git
src-git nss_packages https://github.com/LiBwrt/nss-packages.git
```

要点：

- packages/luci 来自 ImmortalWrt，routing/telephony 来自 OpenWrt 官方，另有 LiBwrt 自己的 `nss_packages` feed **[来源 16]**。这与 README「LuCI 和 Packages 用 ImmortalWrt 的」一致 **[来源 2]**。
- **[未验证]** 25.12-nss 分支上每行是否带 `;openwrt-25.12` 之类分支后缀、nss_packages 钉哪个分支。**克隆后先 `cat feeds.conf.default` 再动手，不要凭本文改写它**——feed 分支与源码分支错配是 kmod 装不上、包冲突的常见源头。
- 通行流程：`./scripts/feeds update -a && ./scripts/feeds install -a` 后再放 `.config`、`make defconfig` **[来源 11/12 的 README 流程]**。
- 有衍生构建记录：`nss_packages` / `sqm_scripts_nss` 是编译期从源码烘入、从未发布到公开 apk 镜像，所以设备上 `apk update` 更新不了它们；25.12 用 apk 而非 opkg，feed 签名/URL 需与镜像内 keyring 匹配 **[来源 17，第三方衍生构建的说明，未在 laipeng 固件上验证]**。推论（标注为推论）：**凡 kmod 类包都别指望事后 apk 补装，全部烘进镜像**，这正是本次云编译的根本原因。
- 另有其他 CI 的 IPQ 配置写 `CONFIG_FEED_nss_packages=n`（称 NSS 已集成进源码树）**[来源 18]**，与上文 feed 存在一说冲突——**[未验证]** laipeng 当前 config 里该符号取值；复现时原样保留 IPQ60XX.config 的取值，不要自作主张改。

## 3. NSS 如何开启（config 符号）

**没有单一总开关。** NSS 在这条线里是「源码树已集成 NSS 补丁与驱动 + 选对 target/device 后默认带入 NSS 包 + 若干 `CONFIG_NSS_*` / `CONFIG_PACKAGE_kmod-qca-nss-*` 符号」三层叠加：

### 3.1 源码层（已集成，无需自己打补丁）

LibWrt 融合 JiaY-shi、qosmio 的 NSS 代码，IPQ60XX 的 NSS 与双频 WiFi Offload 均支持 **[来源 2]**；laipeng 的 IPQ60XX 固件自述「开启全功能NSS」**[来源 1]**。换言之，**用对源码仓+分支，NSS 就已在**；用官方 OpenWrt 源码则没有这套东西（官方 qualcommax 是另一套 PPE/EDMA 路线，不在本单元范围）。

### 3.2 包层（kmod-qca-nss-*）

衍生构建与论坛配置中出现的典型 NSS 包集 **[来源 17/19/20，非 laipeng 当前 config 全文，未逐项验证]**：

```
CONFIG_PACKAGE_kmod-qca-nss-dp=y          # NSS 数据面驱动
CONFIG_PACKAGE_kmod-qca-nss-drv=y         # NSS 核心驱动
CONFIG_PACKAGE_kmod-qca-nss-ecm=y         # 连接管理/加速
CONFIG_PACKAGE_kmod-qca-nss-crypto=y      # NSS 加密
CONFIG_PACKAGE_kmod-qca-mcs=y             # 组播侦听
CONFIG_PACKAGE_nss-firmware-ipq6018=y     # IPQ6018 NSS 固件
CONFIG_PACKAGE_sqm-scripts-nss=y          # NSS 版 SQM
# qca-nss-clients 系列（按需）：
CONFIG_PACKAGE_kmod-qca-nss-drv-pppoe=y
CONFIG_PACKAGE_kmod-qca-nss-drv-bridge-mgr=y
CONFIG_PACKAGE_kmod-qca-nss-drv-vlan-mgr=y
CONFIG_PACKAGE_kmod-qca-nss-drv-igs=y
CONFIG_PACKAGE_kmod-qca-nss-drv-mirror=y
CONFIG_PACKAGE_kmod-qca-nss-drv-qdisc=y
CONFIG_PACKAGE_kmod-qca-nss-drv-l2tpv2=y
CONFIG_PACKAGE_kmod-qca-nss-drv-pptp=y
CONFIG_PACKAGE_kmod-qca-nss-drv-map-t=y
CONFIG_PACKAGE_kmod-qca-nss-drv-tun6rd=y
CONFIG_PACKAGE_kmod-qca-nss-drv-tunipip6=y
CONFIG_PACKAGE_kmod-qca-nss-drv-match=y
CONFIG_PACKAGE_kmod-qca-nss-drv-lag-mgr=y
CONFIG_PACKAGE_kmod-qca-nss-drv-netlink=y
```

一份旧的完整 .config 里这些多以 `CONFIG_DEFAULT_kmod-qca-nss-dp=y`、`CONFIG_DEFAULT_kmod-qca-nss-drv=y`、`CONFIG_DEFAULT_kmod-qca-nss-ecm=y`、`CONFIG_DEFAULT_nss-firmware-ipq6018=y` 形式出现，即 **target/device 默认带入**，不写进 seed 也会进来 **[来源 21，旧 4.4 内核时代配置，仅证明「默认带入」机制，包名以现源码为准]**。

**复现原则：NSS 包集不要手写。** 直接以 laipeng 的 `IPQ60XX.config` + `General.config`（或 Release 资产里的完整 `IPQ60XX.config`）为基底，只做增量增删；手写包集必然漏项或与默认项打架。

### 3.3 功能/固件版本层（CONFIG_NSS_*）

- 功能开关形如 `CONFIG_NSS_DRV_IGS_ENABLE=y`、`CONFIG_NSS_DRV_L2TP_ENABLE=y`、`CONFIG_NSS_DRV_MAPT_ENABLE=y`、`CONFIG_NSS_DRV_PPTP_ENABLE=y`、`CONFIG_NSS_DRV_SHAPER_ENABLE=y`、`CONFIG_NSS_DRV_BRIDGE_ENABLE=y`、`CONFIG_NSS_DRV_IPV6_ENABLE=y` **[来源 19/22，其他构建的 config 样本]**。
- NSS 固件版本是单选：`CONFIG_NSS_FIRMWARE_VERSION_11_4=y` / `_12_2=y` / `_12_5=y` 三选一。README 功能矩阵注明个别功能（如 RMNET）需 11.4，IPSEC/TLS/DTLS 等在 11.4–12.5 均不可用 **[来源 2]**；其他构建有选 12.2 的 **[来源 22]**，也有实测镜像跑 12.5 的 **[来源 23]**，还有 fork 选 11.4 并开 `CONFIG_ATH11K_NSS_MESH_SUPPORT=y` 的 **[来源 15]**。
- **[未验证] laipeng 当前 IPQ60XX 选的是哪个 NSS 固件版本。** 固件版本必须与驱动 ABI 匹配，选错 NSS 起不来。**复现时原样保留基底 config 的选择，禁止顺手「升级」到 12.5。**
- 内存 profile 相关符号在各构建中常见：`CONFIG_ATH11K_MEM_PROFILE_512M=y`、`CONFIG_IPQ_MEM_PROFILE_512=y`、`CONFIG_KERNEL_IPQ_MEM_PROFILE=512`，且存在 1G/1024 变体（以 `# CONFIG_ATH11K_MEM_PROFILE_1G is not set`、`# CONFIG_IPQ_MEM_PROFILE_1024 is not set` 形式出现）**[来源 22]**。用户机器已改 1GB RAM：**[未验证]** 切到 1024 profile 在 cmiot_ax18 上是否安全/有收益。建议首版复现保持基底的 512 profile 先跑通（512 profile 在 1GB 机器上只是 NSS 预留内存按 512 算，不会起不来——此为推论，未实测），跑通后再单独一版试 1024 并对比。

## 4. cmiot_ax18 device 定义

- 机型标识：`cmiot_ax18`，target 为 `qualcommax` / subtarget `ipq60xx` **[已核实，来源 13/24]**。
- 多机型（multi-profile）写法（laipeng 这类平台包的写法）**[来源 15/24]**：

```
CONFIG_TARGET_qualcommax=y
CONFIG_TARGET_qualcommax_ipq60xx=y
CONFIG_TARGET_MULTI_PROFILE=y
CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_cmiot_ax18=y
CONFIG_TARGET_DEVICE_PACKAGES_qualcommax_ipq60xx_DEVICE_cmiot_ax18="ipq-wifi-cmiot_ax18"
```

  其中 `CONFIG_TARGET_DEVICE_PACKAGES_...="ipq-wifi-cmiot_ax18"` 在多个 IPQ60XX config 中出现（WiFi 版）；NoWiFi 版则把该值置空并关掉 ath11k 全家 **[来源 25/26]**。用户要 WiFi，保留 `ipq-wifi-cmiot_ax18`。
- 单机型写法（只编 AX18 时）**[来源 27 的符号形式]**：

```
CONFIG_TARGET_qualcommax=y
CONFIG_TARGET_qualcommax_ipq60xx=y
CONFIG_TARGET_qualcommax_ipq60xx_DEVICE_cmiot_ax18=y
```

  两种写法的符号不同（`CONFIG_TARGET_DEVICE_...` vs `CONFIG_TARGET_..._DEVICE_...`），混写会被 defconfig 静默丢弃。**建议保留 multi-profile 写法但只留 cmiot_ax18 一台**：与基底 config 结构一致、diff 最小；删掉其他机型主要省编译时间，对 rootfs 体积影响有限（各机型差异包靠 DEVICE_PACKAGES 隔离）。
- 无线相关默认包：`ath11k-firmware-ipq6018`、`kmod-ath11k-ahb`、`ipq-wifi-cmiot_ax18`（校准数据）在 WiFi 版中为隐式/默认启用 **[来源 21/26]**。
- 镜像命名：`libwrt-qualcommax-ipq60xx-cmiot_ax18-squashfs-factory.ubi`（工厂刷入）/ `libwrt-qualcommax-ipq60xx-cmiot_ax18-squashfs-sysupgrade.bin`（系统升级）**[来源 13]**。用户现机已是 LibWrt，日常用 sysupgrade 包；factory.ubi 是救砖/首刷路径，保留产物即可。
- **[未验证]** 以下 device 定义细节搜索未拿到一手 `ipq60xx.mk` / DTS 原文，克隆后必须实查，不得凭本文假设：
  - `DEVICE_PACKAGES`、闪存布局、`IMAGE_SIZE` / `BLOCKSIZE` / `PAGESIZE` 等在 `target/linux/qualcommax/image/ipq60xx.mk` 中的 cmiot_ax18 段；
  - DTS 中内存节点是否写死（改 1GB 后靠 CDT/U-Boot 识别还是 DTS 写死，直接影响要不要改 DTS）；
  - 镜像大小上限与用户 96.5MB rootfs 分区的关系——**编译后必须实测 sysupgrade.bin / rootfs 大小 < 96.5MB 并留余量**，超限会在刷机时才爆；
  - 官方 OpenWrt 对 AX18/ZN-M2 的支持状态论坛有争议帖（称原厂内存 <512MB 不合官方门槛、DTS 在 GitHub 上有）**[来源 28]**——这解释了为何要走 LibWrt/laipeng 这条带机型定义的线，不要指望官方源码直接编。

## 5. 加 kmod-tun / kmod-inet-diag

两行符号，写进 seed `.config`（基底 config 之后、`make defconfig` 之前）**[符号已核实，来源 5/6]**：

```
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_kmod-inet-diag=y
CONFIG_PACKAGE_kmod-netlink-diag=y
```

- `kmod-tun`：TUN/TAP 虚拟网卡，OpenClash TUN 模式必需 **[来源 7/10]**；`kmod-inet-diag`：socket 诊断，OpenClash PROCESS-NAME 规则必需 **[来源 10]**；`kmod-netlink-diag` 常与前两者成套出现（sing-box/passwall 系依赖）**[来源 5/6]**，一并烘入成本极低，建议带上。
- 它们是源码树内 `package/kernel/linux/modules/` 下的内核包（kmod-tun 在 netsupport.mk 一类文件里）**[来源 29]**，**不需要加 feed、不需要改 kernel config**；menuconfig 路径为 Kernel modules → Network Support 一带（旧文档路径 **[来源 30]**，现行菜单层级未验证，用符号直写更可靠）。
- 必须 `=y` 烘入 rootfs。`=m` 只生成 apk，设备上再装会撞内核 vermagic 匹配问题 **[来源 7]**——这正是现固件的坑，不要重蹈。
- 验证：`make defconfig` 后 `grep -E 'kmod-(tun|inet-diag)' .config` 必须仍为 `=y`（被依赖问题静默丢弃是常见翻车）；编译后查 `IPQ60XX.manifest` / 镜像内 `/lib/modules/*/tun.ko*`、`inet_diag.ko*` 是否存在。**[未验证]** 基底 config 里是否已有 `# CONFIG_PACKAGE_kmod-tun is not set` 之类显式关闭行——若有，后写的 `=y` 需确保覆盖顺序正确（同一符号以最后出现为准，此为 Kconfig 通例，落地时 grep 全文确认只剩一个有效值）。

## 6. 加 OpenClash feed

三条路线，按优先级：

### 路线 A（首选）：用 ImmortalWrt luci feed 自带包

LibWrt 的 luci feed 本就来自 ImmortalWrt **[来源 2/16]**；第三方安装指南称 ImmortalWrt 包 feed 已含 `luci-app-openclash`，可直接装，版本可能旧于 GitHub Release **[来源 7，未验证到一手]**。落地动作：feeds install 后先查

```sh
ls package/feeds/luci/applications/ | grep -i openclash
find feeds/luci -maxdepth 3 -iname '*openclash*'
```

查到则只需在 seed 里加 `CONFIG_PACKAGE_luci-app-openclash=y`。**查不到就走路线 B，不要假设它在。**

### 路线 B：加 vernesong/OpenClash feed

多家构建脚本的通行写法是在 feeds 更新**之前**追加 **[来源 8/9]**：

```sh
echo "src-git openclash https://github.com/vernesong/OpenClash.git" >> feeds.conf.default
./scripts/feeds update -a
./scripts/feeds install -a
```

然后 seed 加 `CONFIG_PACKAGE_luci-app-openclash=y`。注意：

- 该仓结构为根目录下 `luci-app-openclash/` 子目录放包 **[来源 10/31]**，作为 feed 引入是社区通行做法 **[来源 8/9]**，但**官方 README 的正规编译法是路线 C**，feed 法属社区惯例 **[标注：未获官方背书]**。
- 若路线 A 的包也存在，两边同名 `luci-app-openclash` 会冲突/覆盖，feeds install 时留意 warning，**只保留一个来源**。
- 建议写进 `feeds.conf`（用户文件，优先于 `feeds.conf.default`）而非改 `.default`，便于与上游 diff 时看清自己的改动 **[来源 32 的 feeds 机制说明]**；但若沿用 laipeng CI 的脚本流程，它可能只认 `.default`——**[未验证]**，以克隆后 CI 脚本实查为准。

### 路线 C：官方 README 法（拷包进 package/）

把 `luci-app-openclash` 文件夹拷至源码 `package/` 目录下随固件编译，menuconfig 选 LuCI → Applications → luci-app-openclash **[已核实，来源 10]**。适合想钉死某个 OpenClash 版本时用；缺点是升级要手动换目录。

### 依赖（无论哪条路线都要核）

- OpenClash Makefile 的条件依赖：firewall4 时选 `kmod-nft-tproxy` + `dnsmasq_full_nftset`，非 firewall4 时选 iptables 系（`kmod-ipt-nat`、`iptables-mod-tproxy`、`iptables-mod-extra`、`dnsmasq_full_ipset`、`ipset`），恒选 `kmod-inet-diag`、`luci-compat` **[来源 33，DeepWiki 解析的 Makefile，版本 0.47.156 时期]**。
- 运行时依赖清单（fw4/apk 版）：`bash dnsmasq-full curl ca-bundle ip-full ruby ruby-yaml kmod-tun kmod-inet-diag unzip kmod-nft-tproxy luci-compat luci luci-base` **[来源 7]**。
- 即便 Makefile 恒选 `kmod-inet-diag`，仍按 §5 在 seed 里**显式**写 `kmod-tun`/`kmod-inet-diag` 为 `=y`，不依赖传递依赖的脸色；defconfig 后逐项 grep 核对上面清单是否全部 `=y`。
- 25.12 是 apk 包格式（`.apk`），24.10 及以前是 `.ipk`，不可混用 **[来源 7/34]**；云编译烘入则无此问题，但后续手动装包时注意。
- Mihomo 核心不在 luci-app-openclash 包内，首次启动时另行下载 **[来源 34]**——rootfs 96.5MB 预算里要给核心与配置留空间；若想把核心也烘进镜像，属额外定制，**[未验证]** 本单元未查 laipeng/ImmortalWrt 侧是否有现成 mihomo 包可选。

## 7. 复现配方（骨架）

```sh
# 1) 源码：与当前 Release 对齐
git clone -b 25.12-nss --single-branch https://github.com/laipeng668/openwrt-6.x.git libwrt
cd libwrt
cat feeds.conf.default          # 先实查 feed 分支钉版，不要盲改（§2）

# 2) OpenClash：先查 luci feed 是否自带（路线 A），没有再加 feed（路线 B，须在 update 前）
# echo "src-git openclash https://github.com/vernesong/OpenClash.git" >> feeds.conf.default

# 3) feeds
./scripts/feeds update -a && ./scripts/feeds install -a
ls package/feeds/luci/applications/ | grep -i openclash   # 路线 A 判定

# 4) 基底 config：用 laipeng CI 的 IPQ60XX.config + General.config 拼接
#    [未验证] 拼接顺序与 Roc-script.sh 的额外改动——克隆 openwrt-ci-roc 后照其 workflow 实查
#    或直接用 Release 资产的完整 IPQ60XX.config 作基底（最接近现固件）

# 5) 增量符号（追加到 .config 末尾）
cat >> .config <<'EOF'
CONFIG_PACKAGE_kmod-tun=y
CONFIG_PACKAGE_kmod-inet-diag=y
CONFIG_PACKAGE_kmod-netlink-diag=y
CONFIG_PACKAGE_luci-app-openclash=y
EOF

# 6) 展开并核对符号未被丢弃
make defconfig
grep -E 'CONFIG_PACKAGE_(kmod-tun|kmod-inet-diag|kmod-netlink-diag|luci-app-openclash)=y' .config
grep -E 'CONFIG_NSS_FIRMWARE_VERSION|CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_cmiot_ax18' .config

# 7) 编译与产物核对
make download -j$(nproc)
make -j$(nproc) V=s   # 失败时退 make -j1 V=s 看首错
ls -lh bin/targets/qualcommax/ipq60xx/*cmiot_ax18*
```

机型裁剪（可选，建议）：在基底 config 中只保留 `cmiot_ax18` 一行 DEVICE，其余机型行删除或置 `# ... is not set`，保留 `CONFIG_TARGET_MULTI_PROFILE=y` 与 cmiot_ax18 的 DEVICE_PACKAGES 行（§4）。**[未验证]** General.config 里是否有按机型区分的段落，裁剪前通读。

## 8. 未验证清单（落地前必须实查）

1. 用户现机固件与 laipeng IPQ60XX Release（kernel 6.12.122 / hash bbea0b0…）是否同一产物。
2. `laipeng668/openwrt-6.x` 25.12-nss 与 `LiBwrt/LibWrt` 25.12-nss 的 diff；其 `feeds.conf.default` 实际内容与分支钉版。
3. `openwrt-ci-roc` 当前 workflow：config 拼接顺序、Roc-script.sh 改了什么（默认 IP/主题/密码从哪来）、是否改 feeds。
4. 基底 config 中 NSS 固件版本选择（11.4/12.2/12.5）、`CONFIG_FEED_nss_packages` 取值、内存 profile（512/1024）、kmod-tun/inet-diag 是否被显式关闭。
5. `ipq60xx.mk` 中 cmiot_ax18 的 IMAGE_SIZE 等定义、DTS 内存节点、产物大小 vs 96.5MB rootfs。
6. ImmortalWrt luci feed（25.12 分支）是否真含 luci-app-openclash 及其版本；与 vernesong feed 版的取舍。
7. 上游 LibWrt 默认密码（各来源不一致）；laipeng 版为无密码 **[来源 1]**，刷机后第一件事设 root 密码并改默认 IP（如需）。

## 来源

1. laipeng668/openwrt-ci-roc IPQ60XX Release（当前版，kernel 6.12.122）：https://github.com/laipeng668/openwrt-ci-roc/releases/tag/IPQ60XX
2. LiBwrt/LibWrt README（经 GitHot 镜像抓取）：https://githot.net/projects/LiBwrt/LibWrt
3. LibWrt 项目索引（分支/版本/克隆命令）：https://hysenlabs.com/projects/libwrt-libwrt ；https://gittrend.io/repo/LiBwrt/LibWrt
4. laipeng668 GitHub 主页（仓库清单与简介）：https://github.com/laipeng668
5. VIKINGYFY/OpenWRT-CI GENERAL.txt（kmod-inet-diag/kmod-tun 符号样本）：https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Config/GENERAL.txt
6. breeze303/openwrt-ci 代理/VPN 栈解析（kmod-tun/kmod-inet-diag 在 IPQ60XX config 中的位置）：https://deepwiki.com/breeze303/openwrt-ci/6.2-proxy-and-vpn-stack
7. OpenClash 安装指南（依赖清单、kmod 内核匹配、ImmortalWrt feed 含 OpenClash 之说）：https://openclash.app/openclash-openwrt-installation-guide/
8. 构建脚本加 OpenClash feed 的实例：https://github.com/tfnhui/immortalwrt-mt798x-25.12/commit/08ea0ceead58b5ff0e09ec0dac4a90ab18dfe2c0
9. Docker 构建例中 `src-git openclash https://github.com/vernesong/OpenClash.git`：https://hub.docker.com/r/zhanggaoxing/immortalwrt-mt798x-builder
10. OpenClash README（依赖、拷包编译法，fork 镜像）：https://github.com/Ranx5/OpenClash ；https://github.com/1715173329/OpenClash/
11. LiBwrt/openwrt-6.x 旧 README（feeds 流程、旧克隆地址）：https://github.com/keben12345/openwrt-6.x
12. 同上另一 fork：https://github.com/1115919577/LiBwrt-openwrt-6.x
13. laipeng IPQ60XX Release 资产清单（2026-12-10 版抓取，含 cmiot_ax18 镜像名）：https://github.com/laipeng668/openwrt-ci-roc/releases/tag/IPQ60XX
14. laipeng668/openwrt-ci-roc DeepWiki（2025-05 旧结构，已过期）：https://deepwiki.com/laipeng668/openwrt-ci-roc ；https://deepwiki.com/laipeng668/openwrt-ci-roc/4.2-build-workflows
15. Zhe28 fork 的 IPQ60XX.config（格式样本）：https://github.com/Zhe28/openwrt-ci-roc/blob/master/configs/IPQ60XX.config
16. LiBwrt/openwrt-6.x feeds.conf.default 解析：https://deepwiki.com/LiBwrt/openwrt-6.x/6.1-package-feeds-configuration
17. 衍生 LibWrt 构建说明（apk、nss_packages 不可远程更新）：https://github.com/miyukowo/libwrt-jdc-ax1800-pro
18. davidtall/OpenWRT-CI 高通平台解析（CONFIG_FEED_nss_packages=n 之说）：https://deepwiki.com/davidtall/OpenWRT-CI/4.1-qualcomm-platforms
19. OpenWrt 论坛 Qualcommax NSS Build（NSS 包与 CONFIG_NSS_DRV_* 样本）：https://forum.openwrt.org/t/qualcommax-nss-build/148529?page=317
20. NSS seed config 样本：https://github.com/jokubasver/openwrt-ipq/blob/3dac917cc738d0119291a599e6e96869f1aa98ee/nss-setup%2Fconfig-nss-ipq60xx.seed
21. 旧完整 .config（CONFIG_DEFAULT_kmod-qca-nss-* 默认带入机制）：https://raw.githubusercontent.com/Wanzi-z/ax18usb-ipq600-fix/main/default.config
22. breeze303 IPQ60XX 6.12 config 结构解析（NSS 固件版本、内存 profile 符号）：https://deepwiki.com/breeze303/openwrt-ci/4.1-configuration-file-structure ；https://deepwiki.com/breeze303/openwrt-ci/2.2.1-ipq60xx-6.12-kernel-variants
23. AX6600 实测记录（LibWrt 25.12-SNAPSHOT、NSS 固件 12.5）：https://lyrids.github.io/openwrt-ax6600/
24. IPQ60XX 机型表（cmiot_ax18 符号）：https://deepwiki.com/VIKINGYFY/OpenWRT-CI/5.2-qualcomm-ipq-platform-configurations
25. cmiot_ax18 DEVICE_PACKAGES 写法实例：https://github.com/KK2018gh/ipq-op/commit/fc0d7a1e0daf5d0bfa6781a748ce1a55eb78cebe
26. WiFi/NoWiFi config 对比（ipq-wifi-cmiot_ax18、ath11k-firmware-ipq6018）：https://deepwiki.com/breeze303/openwrt-ci/4.3-wifi-vs-nowifi-configurations
27. 单机型符号形式样本：https://raw.githubusercontent.com/Cipher2020/Openwrt_Ax1800pro_jdc/main/1.config
28. OpenWrt 论坛 ZN-M2/CMIOT-AX18 支持讨论：https://forum.openwrt.org/t/openwrt-support-for-zn-m2-cmiot-ax18/247964
29. OpenWrt 内核模块组织（kmod-tun 所在文件）：https://deepwiki.com/untangle/openwrt/5-kernel-configuration-and-modules
30. menuconfig 中 kmod-tun 的旧路径：https://www.ewan.cc/node/38
31. OpenClash 仓库结构索引：https://hysenlabs.com/projects/vernesong-openclash
32. feeds.conf 与 feeds.conf.default 优先级机制：https://instagit.com/openwrt/openwrt/working-feeds-conf-external-package-repositories-openwrt/
33. OpenClash Makefile 条件依赖解析：https://deepwiki.com/vernesong/OpenClash/5.1-build-system-and-packaging
34. OpenClash 版本/包格式（25.12 用 .apk、核心另行下载）：https://openclash.app/
