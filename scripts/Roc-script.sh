#!/usr/bin/env bash
set -Eeuo pipefail

WORKSPACE="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
DEVICE_CONFIG_FILE="${1:-${CONFIG_FILE:-}}"
GENERAL_CONFIG_FILE="${2:-${GENERAL_CONFIG_FILE:-configs/General.config}}"
GIT_CLONE_RETRY_COUNT="${GIT_CLONE_RETRY_COUNT:-3}"
THIRD_PARTY_SOURCES_FILE="${THIRD_PARTY_SOURCES_FILE:-$PWD/third-party-sources.txt}"

case "$GIT_CLONE_RETRY_COUNT" in
  '' | *[!0-9]* | 0)
    echo "Error: GIT_CLONE_RETRY_COUNT must be a positive integer" >&2
    exit 1
    ;;
esac

resolve_config_file() {
  local config_file="$1"

  if [ -f "$config_file" ]; then
    printf '%s\n' "$config_file"
  elif [ -f "$WORKSPACE/$config_file" ]; then
    printf '%s\n' "$WORKSPACE/$config_file"
  else
    echo "Error: configuration file was not found: $config_file" >&2
    return 1
  fi
}

CONFIG_FILES=()
if [ -n "$DEVICE_CONFIG_FILE" ]; then
  CONFIG_FILES+=("$(resolve_config_file "$DEVICE_CONFIG_FILE")")
elif [ -f .config ]; then
  # Keep direct invocations compatible with an existing OpenWrt .config.
  CONFIG_FILES+=("$PWD/.config")
else
  echo "Error: pass the device config as the first argument or CONFIG_FILE" >&2
  exit 1
fi
CONFIG_FILES+=("$(resolve_config_file "$GENERAL_CONFIG_FILE")")

config_symbol_enabled() {
  local symbol="$1"

  awk -v symbol="$symbol" '
    { sub(/\r$/, "") }
    $0 == symbol "=y" || $0 == symbol "=m" { enabled = 1; next }
    $0 == symbol "=n" || $0 == "# " symbol " is not set" { enabled = 0 }
    END { exit(enabled ? 0 : 1) }
  ' "${CONFIG_FILES[@]}"
}

target_device_package_enabled() {
  local package_name="$1"

  awk -v package_name="$package_name" '
    { sub(/\r$/, "") }
    /^CONFIG_TARGET_DEVICE_PACKAGES_[^=]+="/ {
      packages = $0
      sub(/^[^"]*"/, "", packages)
      sub(/"$/, "", packages)
      count = split(packages, values, /[[:space:]]+/)
      for (i = 1; i <= count; i++) {
        if (values[i] == package_name) {
          found = 1
        }
      }
    }
    END { exit(found ? 0 : 1) }
  ' "${CONFIG_FILES[@]}"
}

package_enabled() {
  local package_name

  for package_name in "$@"; do
    if config_symbol_enabled "CONFIG_PACKAGE_$package_name" || target_device_package_enabled "$package_name"; then
      return 0
    fi
  done

  return 1
}

clone_with_retry() {
  local target_dir="$1"
  local attempt
  shift

  for ((attempt = 1; attempt <= GIT_CLONE_RETRY_COUNT; attempt++)); do
    rm -rf "$target_dir"
    if git clone "$@" "$target_dir"; then
      return 0
    fi

    if [ "$attempt" -lt "$GIT_CLONE_RETRY_COUNT" ]; then
      echo "Git clone failed; retrying ($((attempt + 1))/$GIT_CLONE_RETRY_COUNT): ${*: -1}" >&2
      sleep $((attempt * 2))
    fi
  done

  echo "Error: git clone failed after $GIT_CLONE_RETRY_COUNT attempts: ${*: -1}" >&2
  return 1
}

record_git_revision() {
  local repo_url="$1"
  local branch="$2"
  local checkout_dir="$3"
  local commit
  local revision

  commit="$(git -C "$checkout_dir" rev-parse HEAD)"
  printf -v revision '%s\t%s\t%s' "$repo_url" "$branch" "$commit"
  grep -Fqx -- "$revision" "$THIRD_PARTY_SOURCES_FILE" || printf '%s\n' "$revision" >> "$THIRD_PARTY_SOURCES_FILE"
}

clone_repository() {
  local repo_url="$1"
  local branch="$2"
  local target_dir="$3"

  clone_with_retry "$target_dir" \
    --depth=1 \
    --no-tags \
    --branch "$branch" \
    --single-branch \
    "$repo_url"
  record_git_revision "$repo_url" "$branch" "$target_dir"
}

mkdir -p "$(dirname "$THIRD_PARTY_SOURCES_FILE")"
printf 'Repository\tBranch\tCommit\n' > "$THIRD_PARTY_SOURCES_FILE"

# 淇敼榛樿IP & 鍥轰欢鍚嶇О & 缂栬瘧缃插悕鍜屾椂闂?sed -i 's/192.168.1.1/192.168.2.1/g' package/base-files/files/bin/config_generate
sed -i "s/hostname='.*'/hostname='Roc'/g" package/base-files/files/bin/config_generate

# ===== AX5-TUNE-BEGIN (generated 2026-12-02) =====
# IPQ6000 / 130MB RAM tuning. Rationale + evidence: AX5-BUILD-INPUT.md.
ax5_cg="package/base-files/files/bin/config_generate"

# 1) PPPoE keepalive default "5 1" = 5s tolerance -> drops every few minutes.
#    ppp.sh only reads `keepalive`; option lcp_echo_* is never read in this tree.
grep -Fq "set network.\$1.password='password'" "$ax5_cg" || { echo "Error: pppoe anchor missing in $ax5_cg" >&2; exit 1; }
sed -i "/set network\.\$1\.password='password'/a\\\t\t\t\tset network.\$1.keepalive='3 10'" "$ax5_cg"
grep -Fq "keepalive='3 10'" "$ax5_cg" || { echo "Error: keepalive injection failed (sed silent failure)" >&2; exit 1; }

# 2) sysctl: min_free_kbytes 16384->8192 and conntrack udp_timeout 30->10.
#    /etc/init.d/sysctl apply_defaults() writes 16384 when MemTotal>64MB, but it runs
#    BEFORE sourcing /etc/sysctl.conf (L39-43), so our values win.
ax5_sysctl="package/base-files/files/etc/sysctl.conf"
mkdir -p "$(dirname "$ax5_sysctl")"
touch "$ax5_sysctl"
sed -i '/^vm\.min_free_kbytes=/d; /^net\.netfilter\.nf_conntrack_udp_timeout=/d' "$ax5_sysctl"
printf 'vm.min_free_kbytes=8192\nnet.netfilter.nf_conntrack_udp_timeout=10\n' >> "$ax5_sysctl"
grep -q '^vm\.min_free_kbytes=8192$' "$ax5_sysctl" || { echo "Error: min_free_kbytes injection failed" >&2; exit 1; }
grep -q '^net\.netfilter\.nf_conntrack_udp_timeout=10$' "$ax5_sysctl" || { echo "Error: conntrack injection failed" >&2; exit 1; }

# 3) zram 63->96MB. This is a uci value (system.@system[0].zram_size_mb), NOT a .config
#    symbol - zram-swap/files/zram.init L17 reads it from uci. zram is compressed memory
#    and does not preallocate, so raising the cap costs no RAM.
ax5_ucidef="package/base-files/files/etc/uci-defaults"
mkdir -p "$ax5_ucidef"
cat > "$ax5_ucidef/99-ax5-memory" <<'AX5MEM'
#!/bin/sh
uci -q set system.@system[0].zram_size_mb='96'
uci -q set system.@system[0].zram_comp_algo='lzo-rle'
uci -q commit system
exit 0
AX5MEM
chmod 0755 "$ax5_ucidef/99-ax5-memory"

# 4) Mount the mtd19 "overlay" partition's data volume on /mnt/data (+24.4MB usable).
#    Attach+mount only - never ubiformat/ubimkvol, that would destroy the OEM config backup.
if [ -f "$WORKSPACE/patches/mount-data" ]; then
  mkdir -p package/base-files/files/etc/init.d
  cp "$WORKSPACE/patches/mount-data" package/base-files/files/etc/init.d/mount-data
  chmod 0755 package/base-files/files/etc/init.d/mount-data
else
  echo "WARN: patches/mount-data missing, skipping data disk" >&2
fi

# 5) Stop autoloading 19 unused kmod (fs/nls/crypto/lib/usb).
#    Clearing AUTOLOAD in the KernelPackage makes the package emit no /etc/modules.d
#    entry, so the module is never loaded at boot; request_module still modprobes on
#    demand. We do NOT use CONFIG_PACKAGE_kmod-*=n: that breaks hard deps
#    (kmod-fs-btrfs<-btrfs-progs, kmod-fs-ntfs3<-luci-app-diskman).
if [ -f "$WORKSPACE/patches/ax5-disable-kmod-autoload.sh" ]; then
  cp "$WORKSPACE/patches/ax5-disable-kmod-autoload.sh" ./ax5-disable-kmod-autoload.sh
  chmod +x ./ax5-disable-kmod-autoload.sh
  ./ax5-disable-kmod-autoload.sh || { echo "Error: kmod autoload disable failed" >&2; exit 1; }
else
  echo "WARN: patches/ax5-disable-kmod-autoload.sh missing, skipping kmod RAM opt" >&2
fi

# 6) SQM / QoS seed script.
#    Hardware shaper drivers (kmod-qca-nss-drv-qdisc, -igs, ifb, nss-ifb) are
#    already in the image. This installs the first-boot config seeder so LuCI
#    shows a prefilled queue (enabled=0 by default; toggle it in LuCI).
if [ -f "$WORKSPACE/patches/sqm-ax5-setup" ]; then
  mkdir -p package/base-files/files/etc/init.d
  cp "$WORKSPACE/patches/sqm-ax5-setup" package/base-files/files/etc/init.d/sqm-ax5-setup
  chmod 0755 package/base-files/files/etc/init.d/sqm-ax5-setup
  grep -Fq "sqm-ax5-setup" package/base-files/files/etc/init.d/sqm-ax5-setup || {
    echo "Error: sqm-ax5-setup copy failed" >&2; exit 1; }
else
  echo "WARN: patches/sqm-ax5-setup missing, skipping SQM seed" >&2
fi
# 7) DSCP classification for cake diffserv4.
#    Writes /etc/nftables.d/10-dscp-classify.nft so fw4 includes it on
#    every reload (rules added by bare nft add are wiped when fw4 rebuilds).
if [ -f "$WORKSPACE/patches/dscp-classify" ]; then
  mkdir -p package/base-files/files/etc/init.d
  cp "$WORKSPACE/patches/dscp-classify" package/base-files/files/etc/init.d/dscp-classify
  chmod 0755 package/base-files/files/etc/init.d/dscp-classify
  grep -Fq "dscp-classify" package/base-files/files/etc/init.d/dscp-classify || {
    echo "Error: dscp-classify copy failed" >&2; exit 1; }
else
  echo "WARN: patches/dscp-classify missing, skipping DSCP rules" >&2
fi

# 8) Unlock the 1608/1800 MHz CPU OPPs (opp-supported-hw 0x1 -> 0xf).
if [ -f "$WORKSPACE/patches/ax5-unlock-cpufreq.sh" ]; then
  cp "$WORKSPACE/patches/ax5-unlock-cpufreq.sh" ./ax5-unlock-cpufreq.sh
  chmod +x ./ax5-unlock-cpufreq.sh
  ./ax5-unlock-cpufreq.sh || {
    echo "Error: ax5-unlock-cpufreq.sh failed" >&2; exit 1; }
else
  echo "WARN: patches/ax5-unlock-cpufreq.sh missing, CPU stays at 1512 MHz" >&2
fi

# 9) Drop the NSS/ath11k defaults from the ipq60xx target.
#    Editing .config is not enough: DEFAULT_PACKAGES in target.mk produces
#    CONFIG_DEFAULT_<pkg>=y, which outranks a user's "is not set". And with
#    ath11k still present, CONFIG_ATH11K_NSS_SUPPORT=y drags in
#    MAC80211_NSS_SUPPORT -> kmod-qca-nss-drv -> all 20 drv-* submodules + ecm.
#    kmod-qca-nss-dp and kmod-qca-ssdk are NOT defaults and stay enabled -
#    they are the ethernet driver for dp1/dp2/dp3/wan.
if [ -f "$WORKSPACE/patches/ax5-drop-nss-defaults.sh" ]; then
  cp "$WORKSPACE/patches/ax5-drop-nss-defaults.sh" ./ax5-drop-nss-defaults.sh
  chmod +x ./ax5-drop-nss-defaults.sh
  ./ax5-drop-nss-defaults.sh || {
    echo "Error: ax5-drop-nss-defaults.sh failed" >&2; exit 1; }
else
  echo "WARN: patches/ax5-drop-nss-defaults.sh missing, NSS defaults stay" >&2
fi

# ===== AX5-TUNE-END =====
luci_system_js="feeds/luci/modules/luci-mod-status/htdocs/luci-static/resources/view/status/include/10_system.js"
firmware_version_anchor="_('Firmware Version'), (L.isObject(boardinfo.release) ? boardinfo.release.description + ' / ' : '') + (luciversion || ''),"
grep -Fq "$firmware_version_anchor" "$luci_system_js" || { echo "Error: LuCI firmware version anchor was not found in $luci_system_js" >&2; exit 1; }
sed -i "s#_('Firmware Version'), (L\.isObject(boardinfo\.release) ? boardinfo\.release\.description + ' / ' : '') + (luciversion || ''),# \
            _('Firmware Version'),\n \
            E('span', {}, [\n \
                (L.isObject(boardinfo.release)\n \
                ? boardinfo.release.description + ' / '\n \
                : '') + (luciversion || '') + ' / ',\n \
            E('a', {\n \
                href: 'https://github.com/laipeng668/openwrt-ci-roc/releases',\n \
                target: '_blank',\n \
                rel: 'noopener noreferrer'\n \
                }, [ 'Built by Roc $(date "+%Y-%m-%d %H:%M:%S")' ])\n \
            ]),#" "$luci_system_js"

# 璋冩暣NSS椹卞姩q6_region鍐呭瓨鍖哄煙棰勭暀澶у皬锛坕pq6018.dtsi榛樿棰勭暀85MB锛宨pq6018-512m.dtsi榛樿棰勭暀55MB锛屽甫WiFi蹇呴』鑷冲皯棰勭暀54MB锛屼互涓嬪垎鍒槸鏀规垚棰勭暀16MB銆?2MB銆?4MB鍜?6MB锛?# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x01000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi
# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x02000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi
# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x04000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi
# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x06000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi

# 璋冭妭IPQ60XX鐨?.5GHz棰戠巼鐢靛帇(浠?.9375V鎻愰珮鍒?.95V锛岃繃浣庡彲鑳藉鑷翠笉绋冲畾锛岃繃楂樺彲鑳藉鍔犲姛鑰楀拰鍙戠儹锛屽叿浣撴暟鍊奸渶瑕佹牴鎹疄闄呮儏鍐佃皟鏁?
# sed -i 's/opp-microvolt = <937500>;/opp-microvolt = <950000>;/' target/linux/qualcommax/patches-6.12/0038-v6.16-arm64-dts-qcom-ipq6018-add-1.5GHz-CPU-Frequency.patch

# Git绋€鐤忓厠闅嗭紝鍙厠闅嗘寚瀹氱洰褰曞埌鏈湴
git_sparse_clone() {
  local branch="$1"
  local repourl="$2"
  local repodir
  local sparse_path
  shift 2

  repodir="$(basename "${repourl%.git}")"
  clone_with_retry "$repodir" \
    --depth=1 \
    --no-tags \
    --branch "$branch" \
    --single-branch \
    --filter=blob:none \
    --sparse \
    "$repourl"
  (
    cd "$repodir"
    git sparse-checkout set "$@"
  )
  record_git_revision "$repourl" "$branch" "$repodir"

  for sparse_path in "$@"; do
    rm -rf "package/$(basename "$sparse_path")"
    mv "$repodir/$sparse_path" package/
  done
  rm -rf "$repodir"
}

# Aria2 & nginx & Go & DDNS & frp & UPnP & Wol
rm -rf feeds/packages/lang/golang
git_sparse_clone master https://github.com/laipeng668/packages lang/golang
mv package/golang feeds/packages/lang/golang

if package_enabled luci-app-aria2 aria2; then
  rm -rf feeds/packages/net/aria2
  git_sparse_clone aria2 https://github.com/laipeng668/packages net/aria2
  mv package/aria2 feeds/packages/net/aria2
fi
if package_enabled ariang; then
  rm -rf feeds/packages/net/ariang
  git_sparse_clone ariang https://github.com/laipeng668/packages net/ariang
  mv package/ariang feeds/packages/net/ariang
fi

if package_enabled nginx nginx-full nginx-ssl luci-app-nginx; then
  rm -rf feeds/packages/net/nginx
  git_sparse_clone nginx https://github.com/laipeng668/packages net/nginx
  mv package/nginx feeds/packages/net/nginx
fi

if package_enabled luci-app-ddns ddns-scripts ddns-scripts-cloudflare; then
  rm -rf feeds/packages/net/ddns-scripts
  git_sparse_clone master https://github.com/laipeng668/packages net/ddns-scripts
  mv package/ddns-scripts feeds/packages/net/ddns-scripts
fi
if package_enabled luci-app-ddns; then
  rm -rf feeds/luci/applications/luci-app-ddns
  git_sparse_clone master https://github.com/laipeng668/luci applications/luci-app-ddns
  mv package/luci-app-ddns feeds/luci/applications/luci-app-ddns
fi

if package_enabled frp frpc frps luci-app-frpc luci-app-frps; then
  rm -rf \
    feeds/packages/net/frp
  git_sparse_clone frp-binary https://github.com/laipeng668/packages net/frp
  mv package/frp feeds/packages/net/frp
fi

frp_luci_paths=()
if package_enabled luci-app-frpc; then
  rm -rf feeds/luci/applications/luci-app-frpc
  frp_luci_paths+=(applications/luci-app-frpc)
fi
if package_enabled luci-app-frps; then
  rm -rf feeds/luci/applications/luci-app-frps
  frp_luci_paths+=(applications/luci-app-frps)
fi
if [ "${#frp_luci_paths[@]}" -gt 0 ]; then
  git_sparse_clone frp https://github.com/laipeng668/luci "${frp_luci_paths[@]}"
  for frp_luci_path in "${frp_luci_paths[@]}"; do
    mv "package/$(basename "$frp_luci_path")" "feeds/luci/$frp_luci_path"
    sed -i '/^LUCI_EXTRA_DEPENDS:=/d' "feeds/luci/$frp_luci_path/Makefile"
  done
fi

if package_enabled luci-app-upnp miniupnpd; then
  rm -rf feeds/packages/net/miniupnpd
  git_sparse_clone master https://github.com/immortalwrt/packages net/miniupnpd
  mv package/miniupnpd feeds/packages/net/miniupnpd
fi
if package_enabled luci-app-upnp; then
  rm -rf feeds/luci/applications/luci-app-upnp
  git_sparse_clone master https://github.com/immortalwrt/luci applications/luci-app-upnp
  mv package/luci-app-upnp feeds/luci/applications/luci-app-upnp
fi

if package_enabled luci-app-wol; then
  rm -rf feeds/luci/applications/luci-app-wol
  git_sparse_clone master https://github.com/immortalwrt/luci applications/luci-app-wol
  mv package/luci-app-wol feeds/luci/applications/luci-app-wol
fi

# Themes and standalone applications. A config application pulls in its theme as a dependency.
if package_enabled luci-theme-argon luci-app-argon-config; then
  rm -rf feeds/luci/themes/luci-theme-argon
  clone_repository https://github.com/jerrykuku/luci-theme-argon master feeds/luci/themes/luci-theme-argon
fi
if package_enabled luci-app-argon-config; then
  rm -rf feeds/luci/applications/luci-app-argon-config
  clone_repository https://github.com/jerrykuku/luci-app-argon-config master feeds/luci/applications/luci-app-argon-config
fi

if package_enabled luci-theme-aurora luci-app-aurora-config; then
  rm -rf feeds/luci/themes/luci-theme-aurora
  clone_repository https://github.com/eamonxg/luci-theme-aurora master feeds/luci/themes/luci-theme-aurora
fi
if package_enabled luci-app-aurora-config; then
  rm -rf feeds/luci/applications/luci-app-aurora-config
  clone_repository https://github.com/eamonxg/luci-app-aurora-config master feeds/luci/applications/luci-app-aurora-config
fi

if package_enabled luci-app-openlist2 openlist2; then
  clone_repository https://github.com/laipeng668/luci-app-openlist2 main package/openlist2
fi

if package_enabled luci-app-lucky lucky; then
  clone_repository https://github.com/gdy666/luci-app-lucky main package/luci-app-lucky
fi

if package_enabled luci-app-wechatpush; then
  rm -rf feeds/luci/applications/luci-app-wechatpush
  clone_repository https://github.com/tty228/luci-app-wechatpush master package/luci-app-wechatpush
fi

if package_enabled luci-app-oaf open-app-filter; then
  rm -rf feeds/luci/applications/luci-app-appfilter feeds/packages/net/open-app-filter
  clone_repository https://github.com/destan19/OpenAppFilter.git master package/OpenAppFilter
fi

if package_enabled luci-app-gecoosac gecoosac; then
  clone_repository https://github.com/laipeng668/luci-app-gecoosac main package/luci-app-gecoosac
fi

if package_enabled luci-app-athena-led luci-i18n-athena-led-zh-cn; then
  clone_repository https://github.com/NONGFAH/luci-app-athena-led main package/luci-app-athena-led
  chmod +x package/luci-app-athena-led/root/etc/init.d/athena_led package/luci-app-athena-led/root/usr/sbin/athena-led
fi

### PassWall & OpenClash ###

if package_enabled luci-app-passwall luci-app-passwall2; then
  # 绉婚櫎 OpenWrt Feeds 鑷甫鐨勬牳蹇冨簱
  rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall-packages main package/passwall-packages
fi

if package_enabled luci-app-passwall; then
  rm -rf feeds/luci/applications/luci-app-passwall
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall main package/luci-app-passwall
fi

if package_enabled luci-app-passwall2; then
  rm -rf feeds/luci/applications/luci-app-passwall2
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall2 main package/luci-app-passwall2
fi

if package_enabled luci-app-openclash; then
  rm -rf feeds/luci/applications/luci-app-openclash
  clone_repository https://github.com/vernesong/OpenClash master package/luci-app-openclash
fi

# 娓呯悊 PassWall 鐨?chnlist 瑙勫垯鏂囦欢
# echo "baidu.com"  > package/luci-app-passwall/luci-app-passwall/root/usr/share/passwall/rules/chnlist

./scripts/feeds update -i -a
./scripts/feeds install -a