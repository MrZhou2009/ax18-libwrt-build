# CMIOT AX18 云编译完整固件方案

设备：IPQ6018，RAM 改 1GB，rootfs 96.5MB，USB extroot。目标：补齐 kmod-tun/kmod-inet-diag，OpenClash 内置，NSS 全开，最强性能。

## 方案（裁决）
- 基线：LiBwrt/LibWrt `25.12-nss`（与现机 laipeng668 包同源，kernel 6.12 系，NSS ECM/DP/crypto/PPPoE + 双频 Wi-Fi NSS offload）。不换 VIKINGYFY owrt（Wi-Fi 过 CPU 无 NSS offload）、不叠 PPE/AQL/dae（与 ECM 互斥，只进实验分支）。
- 必装全 `=y` 烘入：kmod-tun、kmod-inet-diag、kmod-nft-tproxy、OpenClash 全依赖、USB3/ext4/f2fs/exfat/ntfs3、WireGuard、Samba4。清单见 `config/packages.md`，种子 `config/ax18.config`。估 42–57MB，96.5MB 余量足，目标 ≤70MB。
- ath11k 固件钉 `WLAN.HK.2.5.0.1-03982`（避 2.7.0.1 UL-OFDMA 停发 bug）；LibWrt 实际带哪版未验证，刷前抓现机 dmesg 存档，见 `research/05-ath11k-firmware.md`。
- 调优：Fake-IP+TPROXY 为主（TUN 兜底），ECM 接管时 flow_offloading=0，BBR 只作用 mihomo 出站，IRQ 按名绑核。`scripts/tuning.sh apply|check|rollback`。
- Actions：`.github/workflows/build.yml`，public 仓库，冷编预估 1.5–3h，热缓存 30–70min，产物校验 <96.5MiB，actionlint 零报错，未实跑。
- 刷机：无线 sysupgrade 保留配置（禁 -n/-F），旧 extroot overlay 必然失效须重做或改内置 overlay，U-Boot 救砖必须有线（iPad USB-C 网卡提前买好实测）。见 `research/07-flash-rollback.md`。

## 诚实天花板 / 未验证
- 代理流量吃不到 NSS/ECM 加速（本地终结），加速只惠直连；须开「绕过中国大陆IP」。
- NSS 固件版本（11.4/12.2/12.5）、内存 profile 512 vs 1G、LibWrt 无线 blob 版本、IMAGE_SIZE 原文均未一手验证，编译时逐项 grep 核对，MISS 不出包。
- workflow 未实跑；首次编译大概率要修 1–2 轮（feed 冲突/符号被丢）。
- public 仓库全公开：订阅链接、密码绝不进 config/files，刷后路由器上导入。

## 还缺用户什么
1. GitHub 账号 + 建 public 仓库，把本目录推上去，Actions 权限 Read and write。不需 PAT/secret。
2. 现机 dmesg 无线/NSS 版本行（存档对照）。
3. iPad USB-C 转以太网适配器（救砖保险，变砖前实测）。

## 文件
- `research/01..07` 七单元调研（源码/对比/调优/ath11k/Actions/刷机）
- `config/packages.md|packages.config|ax18.config|99-router-tuning.conf`
- `.github/workflows/build.yml`、`scripts/tuning.sh|diy-part1.sh`、`files/` overlay
