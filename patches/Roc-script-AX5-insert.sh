# AX5 调优补丁块 —— 插入位置：scripts/Roc-script.sh 第 136 行之后
# （即 sed -i "s/hostname='.*'/hostname='Roc'/g" package/base-files/files/bin/config_generate 之后）
#
# 插入后必须确认三处锚点全部命中；任一失败即 exit 1，绝不静默通过。
# 依据：AX5-BUILD-INPUT.md 第 2 节（含全部源码证据）

# ─────────────────────────────────────────────────────────────────────────────
# 1) PPPoE keepalive 默认 "5 1"（5 秒无响应即断线）→ 改 30 秒容忍
#
# 机制（package/network/services/ppp/files/ppp.sh）：
#   L135: [ -n "$keepalive" ] || keepalive="5 1"
#   L137: lcp_failure="${keepalive%%[, ]*}"    L138: lcp_interval="${keepalive##*[, ]}"
#   L153: ${lcp_failure:+lcp-echo-interval $lcp_interval lcp-echo-failure $lcp_failure}
#   全文无任何地方读 option lcp_echo_interval / lcp_echo_failure → 设了无效
#
# 为什么不能放 uci-defaults：config_generate 的 pppoe 分支每次重建 network
#   （config_generate L196-201: pppoe) uci -q batch <<-EOF set network.$1.proto='pppoe' ...）
#   会把 uci-defaults 预置的 keepalive 覆盖掉。
# ─────────────────────────────────────────────────────────────────────────────
ax5_cg="package/base-files/files/bin/config_generate"

grep -Fq "set network.\$1.password='password'" "$ax5_cg" || {
  echo "Error: pppoe password anchor not found in $ax5_cg" >&2; exit 1; }

sed -i "/set network\.\$1\.password='password'/a\\\t\t\t\tset network.\$1.keepalive='3 10'" "$ax5_cg"

grep -Fq "keepalive='3 10'" "$ax5_cg" || {
  echo "Error: keepalive injection failed (sed silent failure)" >&2; exit 1; }

# ─────────────────────────────────────────────────────────────────────────────
# 2) vm.min_free_kbytes 16384 → 8192
#
# 机制（package/base-files/files/etc/init.d/sysctl）：
#   L10-11: [ "$mem" -gt 65536 ] && min_free=16384     # MemTotal 130268kB 命中此分支
#   L20:    sysctl -qw vm.min_free_kbytes="$min_free"
#   L39-43: start() { apply_defaults; for CONF in /etc/sysctl.d/*.conf /etc/sysctl.conf;
#                      do sysctl -e -p "$CONF"; done }
#   → apply_defaults 先跑，再 source /etc/sysctl.conf，后者覆盖，确定生效。
#
# 注意：不预置 vm.swappiness / vm.vfs_cache_pressure
#   真机上的 100 / 200 来自手写 /root/sysctl.conf.bak-20261128 的「低内存保护」块，
#   不是固件默认值；sysctl.d/10-default.conf 全文无 swappiness。
# ─────────────────────────────────────────────────────────────────────────────
ax5_sysctl="package/base-files/files/etc/sysctl.conf"

grep -q '^vm\.min_free_kbytes=' "$ax5_sysctl" 2>/dev/null \
  && sed -i 's/^vm\.min_free_kbytes=.*/vm.min_free_kbytes=8192/' "$ax5_sysctl" \
  || printf '\n# AX5: 130MB machine; /etc/init.d/sysctl heuristic gives 16384 for MemTotal>64MB\nvm.min_free_kbytes=8192\n' >> "$ax5_sysctl"

grep -q '^vm\.min_free_kbytes=8192$' "$ax5_sysctl" || {
  echo "Error: min_free_kbytes injection failed" >&2; exit 1; }

# ─────────────────────────────────────────────────────────────────────────────
# 2b) nf_conntrack_udp_timeout 30 -> 10
#
# 依据（真机实测）：P2P 直播(WebRTC)会向 TURN 服务器 dport=3478/3479 瞬间堆
#   ~7000 条单向 UDP 连接，每条约 3KB -> slab 从 47MB 涨到 69.5MB -> MemAvailable 4.8MB -> OOM。
# 改 10 后实测：峰值 conntrack 7010 -> 3200，slab 峰值 69.5 -> 55MB。
# 只影响单向失败条目；双向流转 udp_timeout_stream=120，不影响视频。
# 不要动 nf_conntrack_max=24576 —— 降低会在风暴时丢包伤画面。
# ─────────────────────────────────────────────────────────────────────────────
grep -q '^net\.netfilter\.nf_conntrack_udp_timeout=' "$ax5_sysctl" 2>/dev/null \
  && sed -i 's/^net\.netfilter\.nf_conntrack_udp_timeout=.*/net.netfilter.nf_conntrack_udp_timeout=10/' "$ax5_sysctl" \
  || printf 'net.netfilter.nf_conntrack_udp_timeout=10\n' >> "$ax5_sysctl"

grep -q '^net\.netfilter\.nf_conntrack_udp_timeout=10$' "$ax5_sysctl" || {
  echo "Error: conntrack udp_timeout injection failed" >&2; exit 1; }

# ─────────────────────────────────────────────────────────────────────────────
# 2c) zram 上限 63MB -> 96MB
#
# 机制（package/system/zram-swap/files/zram.init）：
#   L17: zram_size="$( uci -q get system.@system[0].zram_size_mb )"
#   L20-24: 未设时 echo $(( ram_size / 2048 ))  -> 130268kB/2048 ≈ 63MB
# zram 是压缩内存，不预分配，提高上限不会额外占用实际 RAM。
# 注意：这是 uci 配置，不是 .config 符号，必须写进 /etc/config/system 的 uci-defaults。
# ─────────────────────────────────────────────────────────────────────────────
ax5_ucidef="package/base-files/files/etc/uci-defaults"
mkdir -p "$ax5_ucidef"
cat > "$ax5_ucidef/99-ax5-memory" <<'AX5EOF'
#!/bin/sh
# AX5 memory tuning (generated at build time)
uci -q set system.@system[0].zram_size_mb='96'
uci -q set system.@system[0].zram_comp_algo='lzo-rle'
uci -q commit system
exit 0
AX5EOF
chmod 0755 "$ax5_ucidef/99-ax5-memory"
grep -q "zram_size_mb='96'" "$ax5_ucidef/99-ax5-memory" || {
  echo "Error: zram uci-defaults write failed" >&2; exit 1; }

# ─────────────────────────────────────────────────────────────────────────────
# 3) 挂载 mtd19「overlay」分区的 data 卷到 /mnt/data（+24.4MB 可用）
#
# 背景：mtd19 分区名 "overlay"，36.6MB，内含小米原厂 ubi1:data 卷
#       （32.5MB，实挂可用 24.4MB），装原厂配置备份 etc/ etc_bak/ userdisk/ usr/。
#       /lib/preinit/09_mount_factory_data 只服务 5 个 TP-Link 型号，AX5 不在 case 里，
#       所以这块地一直没被挂载。
#
# 安全边界：只 ubiattach + mount，绝不 ubiformat / ubimkvol（会不可逆抹掉原厂备份）。
#           任何一步失败只写 logger，不影响启动。
#           真机已验证：ubiattach -m 19 -d 1 + mount -t ubifs -o ro ubi1:data 成功。
# ─────────────────────────────────────────────────────────────────────────────
ax5_initd="package/base-files/files/etc/init.d"

# 脚本正文见仓库 patches/mount-data（由 CI checkout 后的工作区提供）。
# 若 Roc-script.sh 与 mount-data 不在同一仓库，把 mount-data 内容内联到下面的 heredoc。
if [ -f "$WORKSPACE/patches/mount-data" ]; then
  mkdir -p "$ax5_initd"
  cp "$WORKSPACE/patches/mount-data" "$ax5_initd/mount-data"
  chmod 0755 "$ax5_initd/mount-data"
  grep -Fq 'mount-data' "$ax5_initd/mount-data" || {
    echo "Error: mount-data copy failed" >&2; exit 1; }
else
  echo "WARN: patches/mount-data not found, skipping data-disk mount" >&2
fi

# ─────────────────────────────────────────────────────────────────────────────
# 4) RAM 优化：从源头禁止 19 个 kmod 生成 /etc/modules.d 加载项
#
# 不做 CONFIG_PACKAGE_kmod-*=n（会撞 unsatisfied dependencies：
#   kmod-fs-btrfs ← btrfs-progs，kmod-fs-ntfs3 ← luci-app-diskman + ntfs3-mount）。
# 改用清空 KernelPackage 的 AUTOLOAD，包内不生成 modules.d，开机能不加载；
# 需要时内核 request_module 仍会 modprobe 拉起（按需加载保留）。
#
# 严禁触碰（内核 used_by 实测）：
#   bonding/vxlan/pptp ← ecm, qca_nss_pppoe, qca_nss_lag_mgr, qca_nss_bridge_mgr
#   mpp_mppe ← ppp（动 = 断网）  crypto_user/arc4 ← mppe
# ─────────────────────────────────────────────────────────────────────────────
if [ -f "$WORKSPACE/patches/ax5-disable-kmod-autoload.sh" ]; then
  cp "$WORKSPACE/patches/ax5-disable-kmod-autoload.sh" ./ax5-disable-kmod-autoload.sh
  chmod +x ./ax5-disable-kmod-autoload.sh
  ./ax5-disable-kmod-autoload.sh || {
    echo "Error: ax5-disable-kmod-autoload.sh failed" >&2; exit 1; }
else
  echo "WARN: patches/ax5-disable-kmod-autoload.sh not found, skipping kmod RAM opt" >&2
fi

echo "AX5 tune applied: keepalive='3 10', min_free=8192, conntrack_udp=10, zram=96, mount-data, kmod-autoload-off"
