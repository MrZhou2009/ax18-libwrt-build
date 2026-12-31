# 单元7：刷机 / 回滚方案

> 设备：CMIOT AX18（IPQ6018，RAM 已扩 1GB），暗云扩容 U-Boot（`uboot-cmiot-ax18-mod.bin` + 合并分区 ADT/mibib），`rootfs` 分区 96.5MB。
> 现状：LibWrt 25.12（kernel 6.12.122），默认管理地址曾为 `192.168.2.1`；64GB USB extroot，`/dev/sda1` 为 overlay（另有 swap / 数据分区，以实机 `block info` 为准，不要凭记忆假设分区号与挂载点）。
> 约束：**用户无电脑，只有 iPad / iPhone + Termius。** 本方案所有正常流程必须能纯无线 + SSH 完成；凡是需要有线的路径，单独标注为「变砖后才需要、且现在无线做不到」。

---

## 0. 结论先行（四条红线）

1. **正常升级只走 `sysupgrade` 且必须保留配置**（不加 `-n`）。理由见 §2：不保留配置时新固件 WiFi 可能默认关闭/SSID 未知、管理 IP 可能变化，无电脑、无网线将直接失联，只能等有线救砖。
2. **extroot 的旧 overlay 不能带进新固件。** sysupgrade 后旧 USB overlay 会被 `.extroot-uuid` 校验主动拒绝挂载，这是设计行为、不是故障。禁止删 `.extroot-uuid` 强行复活旧 `upper/`（旧 kmod 与新 kernel hash 绑定、apk 数据库、手工解包的 OpenClash 都会错位）。要么放弃 extroot 用内置 overlay（推荐，前提见 §3A），要么按 §3B 全新重做 extroot。
3. **U-Boot 网页救砖必须有线，无线不可行。** 暗云闭源 U-Boot 不开 WiFi、不发 DHCP（需手动设静态 IP）。iPad/iPhone 直连 WiFi 进不了 U-Boot。唯一移动端路径是 USB-C/Lightning 转以太网适配器 + 网线（未实测，必须在变砖前买好并验证，见 §6）。
4. **刷之前必须在 iPad「文件」App 和 USB 数据分区各存一份旧固件 `factory.ubi` + 新固件 `factory.ubi` + 配置备份。** 变砖时路由器上什么都下载不了。

---

## 1. 刷前预检（Termius SSH 到路由器执行）

```bash
# 身份与版本：确认板型是 cmiot,ax18、当前固件与内核
cat /etc/openwrt_release
ubus call system board
uname -a

# 分区表：确认 rootfs 分区确为扩容版 96.5MB 量级（不是原厂 ~50MB）
cat /proc/mtd
cat /proc/cmdline

# overlay 现状：确认 /overlay 确实挂在 /dev/sda1（extroot 生效中）
mount | grep -E 'overlay|/dev/sd'
df -h / /overlay
block info
uci show fstab

# 内存与负载：sysupgrade 把镜像+配置备份放 RAM，刷前确保空闲充足
free -m
uptime
lsusb
```

判定标准：

- `ubus call system board` 的 `board_name` 应为 `cmiot,ax18`；不是就停，新镜像的设备校验会对不上。
- `/proc/mtd` 里 `rootfs` 分区大小应为 96.5MB 量级（约 `0x60xxxxx` 字节）。若只有 ~50MB，说明扩容分区没生效，**为 96.5MB 布局编译的镜像不能刷**，先停下来核对构建单元的 DTS/分区定义。
- `mount` 显示 `/overlay` 在 `/dev/sda1` 上 → extroot 生效，走 §3 的处理；若 `/overlay` 在 `ubi0_1`/`rootfs_data` 上 → extroot 已失效，刷机更简单，但要先搞清 OpenClash 等软件现在到底装在哪一层。

---

## 2. sysupgrade 保留配置流程（主流程，纯无线可完成）

### 2.1 为什么必须保留配置

- 保留配置时，LAN IP、WiFi SSID/密码、SSH 密钥、root 密码、防火墙、fstab 等 `/etc/config/*` 及改动过的 conffiles 会被打包进 RAM、刷完写回新固件的内置 overlay。重启后 iPad 能按原 SSID 自动重连、Termius 按原 IP 直接登录——这是无电脑场景下唯一不断联的路径。
- 不保留配置（`-n`）时新固件回到出厂默认：LibWrt/OpenWrt 系默认 WiFi 常见为关闭或开放 SSID 未知，管理 IP 也可能与现在不同。无网线就无法重新接入，等于自制变砖。**本机禁止 `-n`。**
- `-F`（force）会跳过设备兼容性校验，同样禁止常规使用；校验不过说明镜像不对，强刷只会砖。

### 2.2 镜像下载到路由器本机（不用 iPad 中转）

镜像由云端构建产出后，直接在路由器上拉取，避免 iPad 下载再 SFTP 上传的双份流量与断点风险：

```bash
cd /tmp
# URL 换成云端构建的实际产物地址；文件名必须是 sysupgrade 格式，不是 factory
wget -O /tmp/fw-sysupgrade.bin '<云端构建 sysupgrade.bin 的下载 URL>'
ls -lh /tmp/fw-sysupgrade.bin
```

若云端产物只能先落 iPad，则用 Termius 的 SFTP 把文件传到路由器 `/tmp/`，其余步骤不变。

### 2.3 镜像大小与完整性校验（刷前强制，三项全过才刷）

```bash
# 1) SHA-256 与构建产物公布的校验值比对（把 <期望值> 换成构建输出的 sha256）
sha256sum /tmp/fw-sysupgrade.bin
echo '<期望的sha256>  /tmp/fw-sysupgrade.bin' | sha256sum -c -

# 2) 镜像字节数必须小于 rootfs 分区字节数（96.5MB 布局）
IMG=$(stat -c %s /tmp/fw-sysupgrade.bin)
ROOTFS_HEX=$(awk '$4=="\"rootfs\"" {print $2}' /proc/mtd)
ROOTFS=$((0x$ROOTFS_HEX))
echo "image=$IMG rootfs_partition=$ROOTFS"
[ "$IMG" -lt "$ROOTFS" ] && echo "SIZE OK" || echo "SIZE FAIL - 禁止刷机"

# 3) sysupgrade 自带校验：设备兼容性 + 镜像格式，只测不刷
sysupgrade -T -v /tmp/fw-sysupgrade.bin; echo "test_exit=$?"
```

判定标准：

- `sha256sum -c` 输出 `OK`；对不上 = 下载损坏或拿错文件，重新下载，不许刷。
- `SIZE OK` 且镜像与分区之间留有余量（UBI 还要放 kernel 卷和 overlay 卷，镜像贴着分区上限也危险；构建单元应保证镜像明显小于 96.5MB）。
- `sysupgrade -T` 退出码为 `0`。非 0（设备不匹配、格式不对）就停，**不许加 `-F` 绕过**。
- 文件名核对：sysupgrade 刷的是 `*-squashfs-sysupgrade.bin`；`*-squashfs-factory.ubi` 是给 U-Boot 的，**两者不可互换**（sysupgrade 刷 factory、U-Boot 刷 sysupgrade 都会出问题）。

### 2.4 执行刷机

```bash
# 刷前最后同步，并确认备份已完成（见 §4，备份没做完不许执行本节）
sync

# 保留配置刷机（默认行为，不加 -n、不加 -F）；-v 输出过程日志
sysupgrade -v /tmp/fw-sysupgrade.bin
```

执行后预期现象（提前告诉用户，避免误判变砖去断电）：

- Termius SSH 会在刷写开始后不久断开，WiFi SSID 消失——**正常**。刷写 + 重启全程约数分钟，期间**绝对禁止断电、禁止拔 USB、禁止按 RESET**。
- 重启完成后原 SSID 恢复，iPad 自动重连；等 1–2 分钟再用 Termius 按原 IP 登录。登录不上先等，不要急着断电重试：首次启动要建内置 overlay、跑 uci-defaults，可能比平时慢。
- 若超过 10 分钟 SSID 仍不出现，再进 §6 回滚判定。

---

## 3. extroot 兼容处理（本机最容易翻车的一环）

### 3.0 原理：为什么旧 extroot 必然失效

- extroot 的 overlay 里存着针对旧固件的全部改动：手工解包的 OpenClash、旧 kernel 的 kmod（与 kernel 版本/hash 强绑定，换内核即失效）、apk 软件包数据库、旧版配置语义。
- OpenWrt 对此有意设防：extroot 分区 `upper/etc/.extroot-uuid` 记录旧 rootfs 的 UUID，sysupgrade 后新 rootfs UUID 变化，`block` 工具校验不符即拒绝挂载旧 overlay，系统回落到内置 overlay 启动。日志里会出现类似 `block: extroot: UUID mismatch`——**看到这行是预期行为，不是变砖。**
- fstab 配置本身（`fstab.overlay.uuid` 指向 sda1）会随保留配置被带进新固件，但因为 UUID 校验拦截，它不会生效，旧数据原封不动留在 sda1 上，可事后挂载抢救文件。
- 推论：**新固件必须把关键包编译进镜像本体**（至少 `block-mount`、`kmod-usb-storage`、`kmod-fs-ext4`、`e2fsprogs`、`kmod-tun`、OpenClash 本体），不能指望刷完再靠 extroot 里的旧包。当前 LibWrt 缺 `kmod-tun`/`kmod-inet-diag` 靠手工解包 OpenClash 的状态，刷机后不会自动延续——这正是云编译要解决的问题，构建单元必须确认这些包在镜像内（`apk info -e` 验证见 §7）。

### 3A. 推荐路线：放弃 extroot overlay，改用内置 overlay + USB 做数据盘

适用前提：新镜像已内置 OpenClash + tun + USB 存储驱动，且 squashfs 镜像大小让 96.5MB 分区留出的内置 overlay 足够装配置与少量包（构建后按 §2.3 的余量判断；OpenClash 核心与规则文件体积要算进去）。

刷前先把 fstab 里的 overlay 条目摘掉（只改配置、不影响当前运行中的 extroot 挂载；这样保留配置带进新固件的 fstab 就不会再指向旧 overlay）：

```bash
# 先看清现有 fstab，确认 overlay 条目名（可能是 fstab.overlay 或 fstab.extroot）
uci show fstab

# 删除 extroot overlay 条目（条目名以实机为准，二选一执行实际存在的那个）
uci -q delete fstab.overlay
uci -q delete fstab.extroot
uci commit fstab
uci show fstab
sync
```

注意：

- **不要删** swap 与数据分区的挂载条目——它们靠 UUID 挂载，新固件内置了 `block-mount`/`kmod-fs-ext4` 后会自动恢复；删了还要重建。
- 删完不要重启、直接进 §2.4 刷机。刷前重启会让系统先回落到内置 overlay（旧状态），徒增变量。
- 刷完后 sda1 上的旧 overlay 数据仍在，需要抢救文件时手动只读挂载：

```bash
mkdir -p /mnt/old-overlay
mount -o ro /dev/sda1 /mnt/old-overlay
ls /mnt/old-overlay/upper/etc/
# 抢救完卸载；确认无用后再考虑格式化 sda1 并入数据分区（破坏性操作，单独确认）
umount /mnt/old-overlay
```

### 3B. 备选路线：刷后全新重做 extroot（内置 overlay 不够用时）

前提：新固件已内置 `block-mount`、`kmod-usb-storage`、`kmod-fs-ext4`、`e2fsprogs`（否则刷完连 USB 都认不了，还得先联网装包，变量太多——构建单元应直接内置）。

刷机并成功登录新固件（此时运行在内置 overlay 上）后执行。**这会清空 sda1 上的旧 overlay，§4 备份没做完不许执行：**

```bash
# 确认新固件认到了 USB、sda1 还是原来的分区
block info
ls -l /dev/sd*

# 挂载 sda1，清空旧 upper/work（旧 overlay 整体作废，只保留已备份的数据）
mkdir -p /mnt/sda1
mount /dev/sda1 /mnt/sda1
rm -rf /mnt/sda1/upper /mnt/sda1/work

# 把当前内置 overlay 复制为新 extroot 的初始 upper
tar -C /overlay -cf - . | tar -C /mnt/sda1 -xf -
ls /mnt/sda1/

# 写入 fstab：用 UUID 而不是 /dev/sda1（设备名会随插拔顺序漂移）
UUID=$(block info /dev/sda1 | sed -n 's/.*UUID="\([^"]*\)".*/\1/p')
echo "uuid=$UUID"
uci -q delete fstab.overlay
uci set fstab.overlay='mount'
uci set fstab.overlay.uuid="$UUID"
uci set fstab.overlay.target='/overlay'
uci set fstab.overlay.enabled='1'
uci commit fstab

# 同一份 fstab 必须同步进 USB 的 upper，否则 pivot 后配置不一致
cp /etc/config/fstab /mnt/sda1/upper/etc/config/fstab
sync
umount /mnt/sda1
reboot
```

重启后验证 extroot 是否真正生效（见 §7）；若第一次重启仍是内置 overlay、日志有 fstab/UUID 相关报错，先再重启一次再判断（首次启动建 overlay 期间 fstab 加载时序问题是已知现象），两次仍不生效就回 §3A 路线，不要反复改。

### 3C. 明确禁止的做法

```bash
# 禁止：删 .extroot-uuid 强行让旧 overlay 挂到新固件上
# rm -f /overlay/etc/.extroot-uuid   # ← 不要执行
```

旧 `upper/` 里的 kmod 与新 kernel 不匹配、apk 数据库与新固件软件包状态不一致、手工解包的 OpenClash 文件与新镜像内置版本叠加，轻则功能错乱，重则起不来且无电脑救砖。网上流传的删 `.extroot-uuid` 技巧只适用于「同版本重刷」等极窄场景，本机跨固件升级禁用。

---

## 4. 备份清单（刷前全部完成，缺一不刷）

备份分三处存放：**USB 数据分区**（不是 sda1 overlay 分区，那个可能被 §3B 清空）、**iPad「文件」App**（Termius SFTP 下载）、构建产物目录。配置备份含订阅链接等敏感信息，只存自己设备，不外发。

```bash
# 先确认数据分区的挂载点（以实机为准，下例 /mnt/sda3 需替换）
df -h
mount | grep /dev/sd
DATA=/mnt/sda3
mkdir -p "$DATA/backup-$(date +%F)"

# 1) 系统配置备份（sysupgrade 官方格式，可在 LuCI/命令行恢复）
sysupgrade -b "$DATA/backup-$(date +%F)/config-backup.tar.gz"

# 2) OpenClash 全量备份（手工解包版本不在 sysupgrade 默认备份范围内，必须单独备）
tar -czf "$DATA/backup-$(date +%F)/openclash-etc.tar.gz" /etc/openclash 2>/dev/null
ls -lh "$DATA/backup-$(date +%F)/"

# 3) 软件包清单与关键配置导出（重装/对照用）
apk list --installed > "$DATA/backup-$(date +%F)/apk-installed.txt" 2>/dev/null \
  || opkg list-installed > "$DATA/backup-$(date +%F)/opkg-installed.txt"
uci export > "$DATA/backup-$(date +%F)/uci-export.txt"
cp /etc/config/fstab "$DATA/backup-$(date +%F)/fstab.bak"
block info > "$DATA/backup-$(date +%F)/block-info.txt"
cat /proc/mtd > "$DATA/backup-$(date +%F)/proc-mtd.txt"
sync
ls -lh "$DATA/backup-$(date +%F)/"
```

清单核对（逐项打勾）：

- [ ] `config-backup.tar.gz`（sysupgrade 配置备份）
- [ ] `openclash-etc.tar.gz`（含 `config.yaml`、订阅、规则；敏感，不外发）
- [ ] 已装软件包清单（apk/opkg 二选一，与当前固件包管理器一致；LibWrt 25.12 为 apk）
- [ ] `uci export` 全量导出 + `fstab.bak` + `block info`（含各分区 UUID）+ `/proc/mtd`
- [ ] 旧固件 `factory.ubi`（当前 LibWrt 的 U-Boot 刷机格式）——存 iPad + USB 数据分区
- [ ] 新固件 `factory.ubi` + `sysupgrade.bin` + 两者的 SHA-256——存 iPad + USB 数据分区
- [ ] 当前 LAN IP、WiFi SSID/密码、root 密码记录在 iPad 本地（刷后失联时对照默认值排查）
- [ ] 上述文件已用 Termius SFTP 拉一份到 iPad「文件」App（只存在路由器 USB 上不算备份完成）

补充：若想让 `/etc/openclash` 今后自动进 sysupgrade 保留范围，可在刷前登记（注意核心二进制体积，内置 overlay 紧张时只登记配置不登记核心）：

```bash
grep -qx '/etc/openclash/' /etc/sysupgrade.conf || echo '/etc/openclash/' >> /etc/sysupgrade.conf
cat /etc/sysupgrade.conf
```

---

## 5. 刷后恢复（按 §3A 路线）

新固件首次启动、Termius 能登录后：

```bash
# 确认运行在内置 overlay、USB 数据/swap 分区已按 UUID 自动挂载
mount | grep -E 'overlay|/dev/sd'
df -h / /overlay
free -m
cat /proc/swaps

# 如 OpenClash 配置未随镜像/保留配置恢复，从 USB 数据分区还原
DATA=/mnt/sda3
ls "$DATA"/backup-*/openclash-etc.tar.gz
# tar -xzf "$DATA"/backup-<日期>/openclash-etc.tar.gz -C /
# /etc/init.d/openclash restart
```

---

## 6. 变砖回滚

### 6.1 先分级，不要一失联就进 U-Boot

| 级别 | 症状 | 处理 |
|---|---|---|
| 假砖 | SSID 消失几分钟后恢复 / IP 没变但 SSH 慢 | 等满 10 分钟；确认 iPad 连的是原 SSID；Termius 重连 |
| 配置砖 | SSID 在、能连 WiFi，但 IP 变了/SSH 不通 | 试默认 IP（LibWrt `192.168.2.1`、通用 OpenWrt `192.168.1.1`）；iPad WiFi 详情里看网关地址即路由器 IP |
| 系统砖 | SSID 永不出现、指示灯异常、重启循环 | 进 U-Boot 网页救砖（§6.2，必须有线） |

另外注意：OpenWrt failsafe 模式同样默认关 WiFi、需有线接 `192.168.1.1`，无电脑场景下与 U-Boot 一样用不了，不要指望它。

### 6.2 U-Boot 网页救砖（必须有线，无线不可行）

原理：暗云闭源 U-Boot 只提供有线 httpd（`192.168.1.1`），**不开 WiFi、不发 DHCP**。iPad/iPhone 的无线网卡在 U-Boot 阶段根本连不上任何信号，不存在「无线进 U-Boot」的可能。

移动端唯一可行路径（**必须在变砖前备好并实测**）：

1. iPad（USB-C 口）+ USB-C 转以太网适配器 + 网线，接路由器任意 LAN 口。iPhone 13 Pro Max 为 Lightning 口，需 Lightning 转以太网适配器（更冷门、供电要求高）；优先用 iPad。
2. 提前实测：适配器接当前正常运行的路由器，iPad「设置 → 以太网」能拿到 IP、能打开路由器管理页——证明适配器与 iPad 兼容。没实测过的适配器在救砖时大概率掉链子。
3. 旧/新固件 `factory.ubi` 提前存进 iPad「文件」App，Safari 上传时从「文件」选取。

救砖步骤：

```text
1. 路由器断电（拔电源或关背面开关）。
2. 用牙签/笔芯按住 RESET 不放，接通电源，持续按住约 7–10 秒，
   直到指示灯状态变化（LAN 灯变红，或 Mesh 灯由闪烁转熄灭/常亮，批次不同以实机为准），松开 RESET。
3. iPad 经以太网适配器+网线接 LAN 口，在「设置 → 以太网」手动设静态 IP：
   IP 192.168.1.2 / 子网掩码 255.255.255.0 / 路由器 192.168.1.1。
4. Safari 打开 http://192.168.1.1 ，进入 U-Boot 刷机页。
5. 点 Update firmware，上传 factory.ubi 格式固件（回滚用旧 LibWrt 的 factory.ubi；
   不要上传 sysupgrade.bin，格式不对）。
6. 等待刷写完成（指示灯由闪烁转常亮、路由器自动重启），全程禁止断电。
7. 重启后恢复出厂默认：管理地址/WiFi 回到该固件默认值，
   用有线（适配器）或默认 WiFi 接入，再恢复 §4 的配置备份与 OpenClash 备份。
```

回滚后恢复配置：

```bash
# 有线或默认 WiFi 登录后，从 USB 数据分区或 iPad SFTP 传回备份并恢复
sysupgrade -r /tmp/config-backup.tar.gz
tar -xzf /tmp/openclash-etc.tar.gz -C /
reboot
```

### 6.3 没有以太网适配器时

- 现场无解：借一台笔记本 + 网线，或买适配器到货后再救。路由器在 U-Boot 模式下断电不会更砖，可以关机等设备。
- 预防大于救砖：刷机前确认 §2.3 三项校验全过、§4 备份齐全、镜像为本机板型与 96.5MB 分区布局编译——满足这些，sysupgrade 路线变砖概率极低，U-Boot 只是兜底。

---

## 7. 验证清单（刷后逐项执行并记录输出）

```bash
# 系统与内核
cat /etc/openwrt_release
uname -r
ubus call system board

# overlay 位置与容量（§3A 应为内置 ubi，§3B 应为 /dev/sda1）
mount | grep overlay
df -h / /overlay
block info
cat /proc/swaps

# tun 与关键包是否内置（云编译的核心目标）
ls -l /dev/net/tun
lsmod | grep -E 'tun|nss|qca'
apk info -e kmod-tun kmod-inet-diag block-mount kmod-usb-storage kmod-fs-ext4 2>/dev/null \
  || opkg list-installed | grep -E 'kmod-tun|kmod-inet-diag|block-mount|kmod-usb-storage|kmod-fs-ext4'

# NSS 加速相关（模块在、日志无报错）
dmesg | grep -iE 'nss|qca' | head -n 30
ls /sys/kernel/debug/qca-nss-drv/ 2>/dev/null | head

# WiFi 状态
iwinfo
uci show wireless | grep -E 'ssid|disabled|channel'

# OpenClash 运行状态
/etc/init.d/openclash status
ps w | grep -i clash | grep -v grep
netstat -lntp 2>/dev/null | grep -E '7890|9090' || ss -lntp | grep -E '7890|9090'
ip tuntap list
ip route | head -n 20

# 连通性：国内直连 + 代理出口（按实际订阅节点调整期望结果）
curl -sI --max-time 10 https://www.baidu.com | head -n 1
curl -sI --max-time 15 https://www.google.com | head -n 1
logread | tail -n 50
```

逐项判定：

- [ ] 版本/内核为新固件预期值，板型仍为 `cmiot,ax18`
- [ ] `/overlay` 挂载位置符合所选路线（§3A 内置 / §3B sda1），容量正常，swap 在 `/proc/swaps` 中
- [ ] `/dev/net/tun` 存在，`kmod-tun`、`kmod-inet-diag` 已内置（不再依赖手工解包）
- [ ] NSS 相关模块加载、`dmesg` 无 NSS 报错（具体模块名以构建单元清单为准）
- [ ] WiFi 双频 SSID 正常广播、iPad/iPhone 能连接、信道/频宽符合原配置
- [ ] OpenClash 进程在跑、7890/9090 监听、TUN 设备存在（若用 TUN 模式）、Fake-IP/DNS 正常
- [ ] 百度与 Google 均可达（Google 经代理），`logread` 无持续报错刷屏
- [ ] LAN IP、DHCP、端口转发等原配置保留无误；root 密码/SSH 密钥可用
- [ ] 重启一次后以上全部仍然成立（防「首次启动正常、重启后 extroot/fstab 失效」类问题）

---

## 8. 参考

- CMIOT AX18 / 兆能 M2 暗云 U-Boot 扩容版（rootfs 96MB）与 U-Boot 网页刷机（有线、静态 IP `192.168.1.2`、上传 factory.ubi）：https://m.163.com/dy/article/KJAIRA0005119NPR.html
- OpenWrt 论坛：extroot 不能跨 sysupgrade 保留、须重做：https://forum.openwrt.org/t/extroot-configuration-across-sysupgrades/161439
- OpenWrt 论坛：`.extroot-uuid` 校验导致升级后 extroot 不挂载的原理：https://forum.openwrt.org/t/solved-sd-card-extroot-stop-auto-mount-after-firmware-upgrade/4310
