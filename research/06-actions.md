# 单元6：GitHub Actions 云编译 workflow

产出：`.github/workflows/build.yml`（单文件、单设备 cmiot_ax18、完整可跑）。
校验：actionlint 1.7.7 零报错；全部 13 段 `run:` 脚本 `bash -n` 通过。未实跑（没有他的 GitHub 仓库，见下「缺什么」）。

## 上游写法核实（2027-01-01 实查原文，非二手总结）

| | laipeng668/openwrt-ci-roc | VIKINGYFY/OpenWRT-CI | 本文件取舍 |
|---|---|---|---|
| 结构 | 入口 workflow（`IPQ60XX-LibWrt.yml`，workflow_dispatch/call）→ 可复用核心 `Build-OpenWrt.yml`（workflow_call，11 个 input）→ 独立 Release job → 独立 Cleanup job | 平台 workflow → 可复用核心 `WRT-CORE.yml`（workflow_call，12 个 input）+ cache-rollover job | 单设备不需要分层，收敛成一个文件一个 job；多机型时再拆 |
| 源码 | IPQ60XX 入口用 `laipeng668/openwrt-6.x.git` 分支 `25.12-nss`（他自己的 fork） | immortalwrt 系，repo/branch 作 input | 直接用官方 `LiBwrt/LibWrt.git` 分支 `25.12-nss`（实查分支存在，HEAD `f82a5494…`）。不用 laipeng fork：少一层不可控改动；若官方缺某补丁再切 |
| runner | `ubuntu-24.04` 钉死，timeout 360 | `ubuntu-latest` | 钉 `ubuntu-24.04`：latest 漂移会让包名/工具链悄悄变；24.04 是 laipeng 现行实证能编 25.12-nss 的版本。LibWrt README 现推荐更新的 Ubuntu，但没必要追新 |
| 构建目录 | `/mnt/openwrt` | `/mnt/build_wrt` 软链为 `./wrt` | `/mnt/openwrt`（/mnt 是 runner 上另一块临时盘，比 workspace 盘宽裕） |
| 依赖 | 一长串 apt 包（ack/antlr3/asciidoc/…/zlib1g-dev） | 精简版 + libdw-dev/python3-pyelftools/zstd 等 | LibWrt README 清单 ∪ VIKINGYFY 补充，`--no-install-recommends` |
| 磁盘清理 | 无显式清理（靠 /mnt） | 无显式清理（靠 /mnt） | **额外加了**：删 dotnet/android/ghc/CodeQL/jvm 等预装 SDK + docker prune。hosted runner 标称仅 14GB SSD，LibWrt 要求 ≥25GB 可用，不清必爆，这是社区云编译的标准动作 |
| 镜像源 | jq 剔除 `projectsmirrors.json` 里大陆镜像 + 删 download.pl 里 gitmirror | jq 剔除 `.cn/`/tencent/aliyun | 照做（runner 在境外，大陆镜像不可达只会拖 download） |
| config 注入 | `configs/<机型>.config` + `configs/General.config` 拼接，DIY 脚本 `scripts/Roc-script.sh` | `Config/GENERAL.txt` + `Config/<机型>.txt` 经 `kconfig.pl +` 合并，`Scripts/Packages.sh`/`Handles.sh`/`Settings.sh` | `config/ax18.config` 单文件（可 dispatch 改路径）+ 可选 `files/` overlay + 可选 `scripts/diy-part1.sh`（feeds 前）/`diy-part2.sh`/`diy.sh`（feeds 后）。缺 config 时自动生成最小种子，保证只有本文件也能跑通。注入后强制钉设备符号并在 defconfig 后校验 `cmiot_ax18` 真被选中，不对直接报错 |
| 缓存 | ccache 与整个 staging_dir **分开两个** actions/cache@v4，key=源码hash+config hash，restore-keys 三级前缀回退；另有 Cleanup job 用 `gh cache delete` 删旧代 | `.ccache`+`staging_dir/host*`+`staging_dir/tool*` 一个 cache，restore/save 分离，key=配置-源码-hash，cache-rollover job 轮换 | 折中：build 缓存（.ccache+staging host/tool，不含 target staging，防旧 target 产物污染）与 dl 缓存分开；restore/save 分离、编译成功才 save；key=分支-设备-源码hash7-config hash，restore-keys 前缀回退上一代。省掉清理 job，靠 10GB 上限 LRU 淘汰 |
| stamp 刷新 | touch staging_dir 里 host/toolchain 的 stamp | touch stamp + 写 `tmp/.build` | 照做：不 touch 的话 make 判定工具链过期全量重编，缓存白恢复 |
| download | `make download -j$(nproc)`，失败 3 次重试、清 <1KB 残包 | 单次 | 照 laipeng：3 次重试+清残包 |
| 编译 | `make -j$(nproc) \|\| make -j1 V=s` | 同左（另带 BUILD_TIME_LOG） | 同左：并行失败自动单线程重跑定位真错误 |
| 产物 | upload-artifact@v4，retention 3 天，compression 0，含 .config/manifest/Packages.tar.gz | 整理改名后直接发 Release，gh api 校验每个附件 sha256 | upload-artifact@v4，retention 14 天，compression 0；只收 `*cmiot_ax18*sysupgrade*`+`*factory*`（不收同 target 其它机型），附 .config/manifest/sha256sums/buildinfo/profiles.json + 自算 SHA256SUMS.txt |
| Release | 独立 job + `ncipollo/release-action@v1`，固定 tag 覆盖更新（allowUpdates+replacesArtifacts） | gh api 建 draft→上传→校验 digest→转正 | 可选（dispatch 勾选才发，默认关）：`gh release create`，tag=`ax18-日期-源码hash7` 每次新 tag 不覆盖，可回滚；不用第三方 action |
| 权限 | 入口 contents:read，Release job 才 contents:write | env 注入 GITHUB_TOKEN | `permissions: contents: write`（发 Release 需要；只跑 artifact 时可收紧为 read） |

设备符号实查：LibWrt `target/linux/qualcommax/image/ipq60xx.mk` 有 `define Device/cmiot_ax18`（FitImage+UbiFit，SOC ipq6000，`ipq-wifi-cmiot_ax18`），故产物名形如 `libwrt-qualcommax-ipq60xx-cmiot_ax18-squashfs-sysupgrade.bin` / `-factory.ubi`，workflow 按通配符收，不写死全名。

## 镜像大小校验

`MAX_IMAGE_BYTES=101187584`（96.5 MiB）。sysupgrade 与 factory 任一 ≥ 上限 → 步骤报错、job 判失败、禁止发 Release；但 artifact 仍上传（`if: always()`）方便下载看差多少。job summary 里有大小对照表。注意这是按 MiB 算的；若分区实际是十进制 96.5MB（96500000 B），把 env 改小即可，宁可误杀不可刷爆。

## 时长预估（未实测，标注依据）

- runner 规格：public 仓库 4 vCPU/16GB，private 只有 2 vCPU/8GB（GitHub 官方 runner 参考；两家上游都跑 public）。单 job 上限 6h，workflow 已写 `timeout-minutes: 360`。
- 冷编译（无缓存）：依赖安装 ~3–5min + 克隆/feeds ~3–5min + download ~5–15min + 编译大头。参照 OpenWrt 论坛 Fastbuild 实测（x86 runner 首次编译 2h22m，通用配置）；LibWrt NSS+LuCI 插件集只会更重。**预估 public 冷编 1.5–3h**，private（2 核）翻倍、逼近 6h 上限有被杀风险——这是必须用 public 的主因。
- 热缓存（ccache+staging+dl 命中）：省掉工具链/host 工具/大部分包重编与全部下载。**预估 30–70min**；只改 config 加一两个包时更快。缓存恢复本身要下载解包数 GB，占几分钟。
- 缓存失效情形：上游大更新（key 变、靠 restore-keys 回退上一代，仍能增量）、7 天没跑（缓存被 GitHub 自动删）、缓存总量超 10GB 被 LRU 淘汰。ccache 已限 4G（`CCACHE_MAXSIZE`），三份缓存（build/dl）合计要压在 10GB 内；若 dl 涨太大，先砍 dl 缓存（它只省下载时间，收益最小）。

## 缺什么账号/东西（他要做的全部动作）

1. **一个 GitHub 账号**（没有就注册，免费）。不需要 PAT、不需要任何 secret——workflow 用自动注入的 `GITHUB_TOKEN` 发 artifact/Release。
2. **建一个 public 仓库**（如 `ax18-libwrt`），把本目录内容推上去：`.github/workflows/build.yml` + `config/ax18.config`（其它单元产出）+ 可选 `files/`、`scripts/`。
   - ⚠️ public = config/files 全公开：**订阅链接、节点信息、WiFi/登录密码绝不能写进 config/files**，刷完机在路由器上再导入。Release 附件同样公开，固件本身无秘密即可。
   - 若坚持 private：2 vCPU/8GB、免费额度 2000 分钟/月，一次冷编就吃掉大半且可能超时被杀，不推荐。
3. 仓库 **Settings → Actions → General**：确认 Actions 已启用；Workflow permissions 选 **Read and write**（发 Release 需要；只用 artifact 可只读）。
4. 触发：仓库 **Actions 页 → Build LibWrt AX18 → Run workflow**（可改 config 路径、勾选发 Release）；或 push 改动 `config/**` 等路径自动触发。跑完在 run 页面底部下载 artifact（保留 14 天）。
5. 本地只需 git 推代码；不需要在自己机器装任何编译环境。

## 已知风险/未验证

- 未实跑：依赖包名按 LibWrt README + 两家上游在 ubuntu-24.04 的现行清单合并，个别包若在 24.04 改名会在「安装编译依赖」步直接报错（apt 找不到包即失败，日志可定位，删掉该包名即可）。
- `staging_dir/host*`/`tool*` 通配缓存是 VIKINGYFY 现行写法，actions/cache 支持通配；若某次恢复出残缺 staging 导致诡异编译错误，dispatch 时关 `use_cache` 冷编一次即可自愈。
- config 若是完整 .config 且选了多设备，校验步会因设备符号对不上报错——这是故意的，防刷错机型。
- schedule 默认注释掉；启用后 public 仓库 60 天无活动会被 GitHub 自动禁用 schedule。
