#!/bin/sh
# tuning.sh — IPQ6018/AX18 内核调优, 可直接跑, 强制非交互, 幂等
# 用法: sh tuning.sh [apply|check|rollback]   (默认 apply)
# 环境变量:
#   ROUTE=auto|vanilla|nss   默认 auto(探测 /sys/kernel/debug/ecm 或 ecm 模块)
#   PROFILE=performance|balanced  默认 performance(governor=performance)
#   BBR=1|0  STEERING=1|0  OFFLOAD=auto|1|0  默认 auto: vanilla=1, nss=0
#   RELOAD_FIREWALL=1|0      UCI 变化时是否 reload firewall, 默认 1
#   DRY_RUN=1                只打印不写
#   SQM_DOWN_KBIT/SQM_UP_KBIT  仅打印 SQM 建议命令, 不自动启用 SQM 服务
# 不改 OpenClash YAML / Fake-IP 段; 不硬编码 IRQ 号(按名匹配)
set -u
export LC_ALL=C

ACTION="${1:-apply}"
ROUTE="${ROUTE:-auto}"
PROFILE="${PROFILE:-performance}"
BBR="${BBR:-1}"
STEERING="${STEERING:-1}"
OFFLOAD="${OFFLOAD:-auto}"
RELOAD_FIREWALL="${RELOAD_FIREWALL:-1}"
DRY_RUN="${DRY_RUN:-0}"
BACKUP_DIR="/etc/router-tuning-backup"
SYSCTL_FILE="/etc/sysctl.d/99-router-tuning.conf"

log()  { printf '[tuning] %s\n' "$*"; }
warn() { printf '[tuning][WARN] %s\n' "$*" >&2; }
run()  { if [ "$DRY_RUN" = 1 ]; then printf '[dry-run] %s\n' "$*"; else eval "$@"; fi; }

detect_route() {
	if [ "$ROUTE" != auto ]; then echo "$ROUTE"; return; fi
	if [ -d /sys/kernel/debug/ecm ] || [ -d /sys/module/ecm ]; then echo nss; else echo vanilla; fi
}
ROUTE_EFF="$(detect_route)"
[ "$OFFLOAD" = auto ] && { [ "$ROUTE_EFF" = nss ] && OFFLOAD=0 || OFFLOAD=1; }

# ---------- check ----------
do_check() {
	log "route=$ROUTE_EFF profile=$PROFILE offload=$OFFLOAD steering=$STEERING bbr=$BBR"
	echo "--- kernel / cpu ---"
	uname -a 2>/dev/null || true
	for g in /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor \
	         /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors \
	         /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq; do
		[ -r "$g" ] && echo "$g = $(cat "$g")"
	done
	for t in /sys/class/thermal/thermal_zone*/temp; do
		[ -r "$t" ] && echo "$t = $(cat "$t") (milliC)"
	done
	echo "--- sysctl ---"
	for k in net.ipv4.tcp_congestion_control net.ipv4.tcp_available_congestion_control \
	         net.core.default_qdisc net.ipv4.conf.all.rp_filter \
	         net.netfilter.nf_conntrack_max net.netfilter.nf_conntrack_count \
	         net.core.rmem_max net.core.netdev_max_backlog; do
		sysctl "$k" 2>/dev/null || echo "$k = <missing>"
	done
	echo "--- uci ---"
	command -v uci >/dev/null 2>&1 && {
		uci -q get firewall.@defaults[0].flow_offloading  | sed 's/^/flow_offloading=/'
		uci -q get firewall.@defaults[0].flow_offloading_hw | sed 's/^/flow_offloading_hw=/'
		uci -q get network.globals.packet_steering | sed 's/^/packet_steering=/'
	}
	echo "--- modules of interest ---"
	lsmod 2>/dev/null | grep -Ei 'ecm|nss|tproxy|tcp_bbr|sch_fq|sch_cake|nf_conntrack' || echo "(none matched)"
	echo "--- ecm (nss route) ---"
	if [ -d /sys/kernel/debug/ecm ]; then
		ls /sys/kernel/debug/ecm/ 2>/dev/null
		for f in /sys/kernel/debug/ecm/front_end_ipv4_stop /sys/kernel/debug/ecm/front_end_ipv6_stop; do
			[ -r "$f" ] && echo "$f = $(cat "$f")"
		done
	else echo "(no /sys/kernel/debug/ecm)"; fi
	echo "--- qdisc ---"
	command -v tc >/dev/null 2>&1 && tc qdisc show 2>/dev/null | head -n 30
	echo "--- interrupts (network-ish) ---"
	grep -Ei 'nss|edma|ppdu|reo|ath|eth|ce[0-9]|xhci' /proc/interrupts 2>/dev/null || true
	echo "--- rps/xps ---"
	for q in /sys/class/net/*/queues/rx-*/rps_cpus /sys/class/net/*/queues/tx-*/xps_cpus; do
		[ -r "$q" ] && echo "$q = $(cat "$q" 2>/dev/null)"
	done
	echo "--- policy routing (tproxy) ---"
	ip rule show 2>/dev/null || true
}

# ---------- helpers ----------
sysctl_key_path() { echo "/proc/sys/$(echo "$1" | tr . /)"; }
apply_sysctl() { # key value
	p="$(sysctl_key_path "$1")"
	if [ ! -e "$p" ]; then log "skip sysctl $1 (missing)"; return; fi
	run "sysctl -w '$1=$2' >/dev/null" && log "sysctl $1=$2"
}
write_file() { # path  (content on stdin)
	if [ "$DRY_RUN" = 1 ]; then log "[dry-run] write $1"; cat >/dev/null; return; fi
	mkdir -p "$(dirname "$1")"
	cat > "$1"
}
backup_once() {
	[ "$DRY_RUN" = 1 ] && return
	mkdir -p "$BACKUP_DIR"
	[ -f "$BACKUP_DIR/.done" ] && return
	[ -f "$SYSCTL_FILE" ] && cp "$SYSCTL_FILE" "$BACKUP_DIR/99-router-tuning.conf.orig" 2>/dev/null || true
	command -v uci >/dev/null 2>&1 && {
		uci -q export firewall > "$BACKUP_DIR/firewall.uci.orig" 2>/dev/null || true
		uci -q export network  > "$BACKUP_DIR/network.uci.orig"  2>/dev/null || true
	}
	g=/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor
	[ -r "$g" ] && cat "$g" > "$BACKUP_DIR/governor.orig" 2>/dev/null || true
	date > "$BACKUP_DIR/.done" 2>/dev/null || true
	log "backup -> $BACKUP_DIR"
}

# IRQ 按名绑核: $1=名字正则 $2=cpu号
bind_irq() {
	[ -r /proc/interrupts ] || return
	awk -v pat="$1" '$NF ~ pat {gsub(/:/,"",$1); print $1}' /proc/interrupts | while read -r irq; do
		f="/proc/irq/$irq/smp_affinity_list"
		[ -w "$f" ] || f="/proc/irq/$irq/smp_affinity"
		if [ -w "$f" ]; then
			if [ "$f" = "${f%_list}" ]; then mask=$((1 << $2)); run "echo $mask > $f"
			else run "echo $2 > $f"; fi
			log "irq $irq ($1) -> cpu$2"
		else log "skip irq $irq (not writable)"; fi
	done
}

# ---------- apply ----------
do_apply() {
	backup_once
	log "apply route=$ROUTE_EFF profile=$PROFILE offload=$OFFLOAD steering=$STEERING bbr=$BBR dry_run=$DRY_RUN"

	# 1) sysctl 持久文件 + 立即生效 (与 config/99-router-tuning.conf 同步)
	QDISC=fq_codel
	if lsmod 2>/dev/null | grep -q '^sch_fq' || [ -e /sys/module/sch_fq ]; then QDISC=fq; fi
	CC=cubic; [ "$BBR" = 1 ] && CC=bbr
	CT_MAX=131072; [ "$PROFILE" = balanced ] && CT_MAX=65536
	write_file "$SYSCTL_FILE" <<EOF
# generated by tuning.sh route=$ROUTE_EFF profile=$PROFILE
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.core.default_qdisc = $QDISC
net.ipv4.tcp_congestion_control = $CC
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_notsent_lowat = 131072
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_max_tw_buckets = 16384
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.ipv4.tcp_rmem = 4096 262144 16777216
net.ipv4.tcp_wmem = 4096 262144 16777216
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.core.netdev_max_backlog = 8192
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 4096
net.ipv4.ip_local_port_range = 1024 65535
net.netfilter.nf_conntrack_max = $CT_MAX
net.netfilter.nf_conntrack_tcp_timeout_established = 7200
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
net.netfilter.nf_conntrack_tcp_timeout_close_wait = 30
net.netfilter.nf_conntrack_tcp_timeout_fin_wait = 30
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 120
net.netfilter.nf_conntrack_icmp_timeout = 10
net.netfilter.nf_conntrack_generic_timeout = 120
vm.swappiness = 10
vm.vfs_cache_pressure = 50
EOF
	# bbr 模块未加载时先尝试加载, 失败则回落 cubic 并告警(不中断)
	if [ "$BBR" = 1 ] && ! grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
		run "modprobe tcp_bbr 2>/dev/null" || true
		grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null \
			|| { warn "bbr unavailable (need kmod-tcp-bbr in build), keeping cubic"; CC=cubic; }
	fi
	apply_sysctl net.ipv4.ip_forward 1
	apply_sysctl net.ipv6.conf.all.forwarding 1
	apply_sysctl net.ipv4.conf.all.rp_filter 2
	apply_sysctl net.ipv4.conf.default.rp_filter 2
	apply_sysctl net.core.default_qdisc "$QDISC"
	apply_sysctl net.ipv4.tcp_congestion_control "$CC"
	apply_sysctl net.ipv4.tcp_fastopen 3
	apply_sysctl net.ipv4.tcp_mtu_probing 1
	apply_sysctl net.ipv4.tcp_slow_start_after_idle 0
	apply_sysctl net.ipv4.tcp_notsent_lowat 131072
	apply_sysctl net.ipv4.tcp_keepalive_time 600
	apply_sysctl net.ipv4.tcp_fin_timeout 15
	apply_sysctl net.ipv4.tcp_tw_reuse 1
	apply_sysctl net.core.rmem_max 16777216
	apply_sysctl net.core.wmem_max 16777216
	apply_sysctl net.core.netdev_max_backlog 8192
	apply_sysctl net.core.somaxconn 4096
	apply_sysctl net.ipv4.tcp_max_syn_backlog 4096
	apply_sysctl net.netfilter.nf_conntrack_max "$CT_MAX"
	apply_sysctl net.netfilter.nf_conntrack_tcp_timeout_established 7200
	apply_sysctl net.netfilter.nf_conntrack_udp_timeout 30
	apply_sysctl net.netfilter.nf_conntrack_udp_timeout_stream 120
	apply_sysctl vm.swappiness 10
	# 多值键走 sysctl -p 文件统一应用(逐键探测已覆盖单值键; 文件应用失败不中断)
	[ "$DRY_RUN" = 0 ] && sysctl -p "$SYSCTL_FILE" >/dev/null 2>&1 || true

	# 2) UCI: flow offload / packet steering
	CHANGED=0
	if command -v uci >/dev/null 2>&1; then
		cur_fo="$(uci -q get firewall.@defaults[0].flow_offloading || echo '')"
		cur_hw="$(uci -q get firewall.@defaults[0].flow_offloading_hw || echo '')"
		cur_ps="$(uci -q get network.globals.packet_steering || echo '')"
		# NSS 路线 steering 与构建自带 smp_affinity 易双写, 默认关; STEERING=1 显式开才开
		PS_VAL=0; [ "$STEERING" = 1 ] && [ "$ROUTE_EFF" = vanilla ] && PS_VAL=1
		[ "$STEERING" = 1 ] && [ "$ROUTE_EFF" = nss ] && warn "nss route: packet_steering left 0 (avoid double-write with smp_affinity); set STEERING=force to override"
		[ "$STEERING" = force ] && PS_VAL=1
		if [ "$cur_fo" != "$OFFLOAD" ] || [ "$cur_hw" != 0 ]; then
			run "uci set firewall.@defaults[0].flow_offloading='$OFFLOAD'"
			run "uci set firewall.@defaults[0].flow_offloading_hw='0'"
			run "uci commit firewall"; CHANGED=1
			log "uci flow_offloading=$OFFLOAD flow_offloading_hw=0"
		else log "uci flow_offloading already $OFFLOAD"; fi
		if [ "$cur_ps" != "$PS_VAL" ]; then
			run "uci set network.globals.packet_steering='$PS_VAL'"
			run "uci commit network"; CHANGED=1
			log "uci packet_steering=$PS_VAL"
			[ -x /etc/init.d/packet_steering ] && run "/etc/init.d/packet_steering restart >/dev/null 2>&1 || true"
		else log "uci packet_steering already $PS_VAL"; fi
		if [ "$CHANGED" = 1 ] && [ "$RELOAD_FIREWALL" = 1 ] && [ -x /etc/init.d/firewall ]; then
			warn "reloading firewall (OpenClash rules rebuild, brief proxy interruption possible)"
			run "/etc/init.d/firewall reload >/dev/null 2>&1 || true"
  [ -x /etc/init.d/openclash ] && /etc/init.d/openclash restart || true
		fi
	else warn "uci not found, skipped UCI section"; fi

	# 3) irqbalance 与手工亲和互斥
	if [ -x /etc/init.d/irqbalance ]; then
		run "/etc/init.d/irqbalance stop >/dev/null 2>&1 || true"
		run "/etc/init.d/irqbalance disable >/dev/null 2>&1 || true"
		log "irqbalance stopped+disabled"
	fi

	# 4) IRQ 亲和(按名)
	if [ -x /etc/init.d/smp_affinity ] && [ "$ROUTE_EFF" = vanilla ]; then
		log "firmware smp_affinity service present (EDMA RX cpu1/TX cpu2), not overriding EDMA IRQs"
	else
		bind_irq '^nss_queue0$' 0; bind_irq '^nss_queue1$' 1
		bind_irq '^nss_queue2$' 2; bind_irq '^nss_queue3$' 3
		bind_irq '^ppdu-end-interrupts-mac1$' 1
		bind_irq '^ppdu-end-interrupts-mac2$' 2
		bind_irq '^reo2host-status$' 0
		bind_irq '^ce[0-9]+$' 3
		bind_irq '^xhci-hcd:usb1$' 3
		bind_irq '^nss_empty_buf_sos$' 0
	fi

	# 5) XPS: 物理口 tx 队列轮转绑核(单队列跳过)
	for d in /sys/class/net/*; do
		iface="${d##*/}"
		case "$iface" in lo|br-*|tun*|utun*|wg*|docker*|veth*) continue;; esac
		n=0; for q in "$d"/queues/tx-*; do [ -d "$q" ] && n=$((n+1)); done
		[ "$n" -le 1 ] && continue
		i=0
		for q in "$d"/queues/tx-*; do
			[ -w "$q/xps_cpus" ] && run "echo $((1 << (i % 4))) > $q/xps_cpus" \
				&& log "xps $iface tx-$i -> cpu$((i % 4))"
			i=$((i+1))
		done
	done

	# 6) governor
	GOV=performance; [ "$PROFILE" = balanced ] && GOV=schedutil
	for c in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
		[ -d "$c" ] || continue
		avail="$(cat "$c/scaling_available_governors" 2>/dev/null || echo '')"
		case " $avail " in *" $GOV "*) ;;
			*) warn "$c governor $GOV not in [$avail], skipped"; continue;; esac
		[ -w "$c/scaling_governor" ] && run "echo $GOV > $c/scaling_governor" \
			&& log "governor $c -> $GOV"
		if [ "$GOV" = schedutil ] && [ -w "$c/schedutil/up_rate_limit_us" ]; then
			run "echo 500 > $c/schedutil/up_rate_limit_us"
		fi
	done
	for t in /sys/class/thermal/thermal_zone*/temp; do
		[ -r "$t" ] || continue
		v="$(cat "$t")"; log "temp $t = $v milliC"
		[ "$v" -gt 85000 ] 2>/dev/null && warn "temp >85C: consider PROFILE=balanced and check cooling"
	done

	# 7) SQM 仅提示(需线速数据, 不自动启用)
	if [ -n "${SQM_DOWN_KBIT:-}" ] && [ -n "${SQM_UP_KBIT:-}" ]; then
		if [ "$ROUTE_EFF" = nss ]; then
			log "SQM(nss): install sqm-scripts-nss, LuCI SQM: wan, down=$SQM_DOWN_KBIT up=$SQM_UP_KBIT, qdisc=fq_codel + nss script; verify tc shows nsstbl+nssfq_codel accel_mode 0"
		else
			log "SQM(vanilla): OFFLOAD=0 required; sqm-scripts cake on wan down=$SQM_DOWN_KBIT up=$SQM_UP_KBIT; verify tc -s qdisc show dev wan / ifb@wan counters grow"
		fi
	fi
	log "done. verify: sh tuning.sh check  (see research/04-kernel-tuning.md §9)"
}

# ---------- rollback ----------
do_rollback() {
	[ -d "$BACKUP_DIR" ] || { warn "no backup at $BACKUP_DIR"; exit 1; }
	if [ -f "$BACKUP_DIR/99-router-tuning.conf.orig" ]; then
		run "cp $BACKUP_DIR/99-router-tuning.conf.orig $SYSCTL_FILE"
	else
		run "rm -f $SYSCTL_FILE"
	fi
	# sysctl 运行时值不自动恢复(需重启或手工 sysctl -w), 明确提示
	warn "sysctl runtime values not auto-restored; reboot or re-apply manually"
	if command -v uci >/dev/null 2>&1; then
		[ -f "$BACKUP_DIR/firewall.uci.orig" ] && run "uci -q import firewall < $BACKUP_DIR/firewall.uci.orig && uci commit firewall"
		[ -f "$BACKUP_DIR/network.uci.orig" ]  && run "uci -q import network  < $BACKUP_DIR/network.uci.orig  && uci commit network"
		[ "$RELOAD_FIREWALL" = 1 ] && [ -x /etc/init.d/firewall ] && run "/etc/init.d/firewall reload >/dev/null 2>&1 || true"
  [ -x /etc/init.d/openclash ] && /etc/init.d/openclash restart || true
	fi
	if [ -f "$BACKUP_DIR/governor.orig" ]; then
		g="$(cat "$BACKUP_DIR/governor.orig")"
		for c in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_governor; do
			[ -w "$c" ] && run "echo $g > $c"
		done
		log "governor restored -> $g"
	fi
	log "rollback done"
}

case "$ACTION" in
	apply)    do_apply ;;
	check)    do_check ;;
	rollback) do_rollback ;;
	*) echo "usage: sh tuning.sh [apply|check|rollback]" >&2; exit 2 ;;
esac
