#!/bin/bash
# ax5-drop-nss-defaults.sh
#
# Removes the NSS acceleration engine and ath11k from the qualcommax
# DEFAULT_PACKAGES, while keeping the ethernet port driver.
#
# Why .config alone cannot do this (verified on real builds v8 and v11):
#   The defaults live in target/linux/qualcommax/Makefile:
#       DEFAULT_PACKAGES += \
#           ... kmod-qca-nss-dp kmod-nss-ifb \
#           kmod-qca-nss-drv kmod-qca-nss-ecm \
#           ... 19 more drv-* submodules ...
#   These expand to CONFIG_DEFAULT_<pkg>=y + CONFIG_MODULE_DEFAULT_<pkg>=y,
#   which outrank a user's "# CONFIG_PACKAGE_x is not set".
#   Editing ipq60xx/target.mk does NOT help: it only lists
#   ath11k-firmware-ipq6018 / nss-firmware-ipq60xx / kmod-qca-nss-crypto,
#   which is exactly why v11 dropped all WiFi yet kept every NSS module.
#
#   Independent of the above, CONFIG_PACKAGE_MAC80211_NSS_SUPPORT=y also has
#   DEPENDS += kmod-qca-nss-drv, so the chain survives even without ath11k.
#
# Removed: kmod-qca-nss-drv, all kmod-qca-nss-drv-* submodules,
#          kmod-qca-nss-ecm, kmod-nss-ifb,
#          kmod-ath11k, kmod-ath11k-ahb, kmod-ath11k-pci.
# Kept:    kmod-qca-nss-dp, kmod-qca-ssdk.
#          qca-nss-dp.ko binds dp1/dp2/dp3/wan in ipq6018-ess.dtsi; remove it
#          and every LAN/WAN interface disappears. Not an acceleration module.
#
# No python/awk dependency on CI: uses only grep + sed + shell. The block is
# rebuilt wholesale so no dangling line continuations are produced.

set -e

MK="target/linux/qualcommax/Makefile"
TAB=$(printf '\t')

[ -f "$MK" ] || { echo "Error: $MK not found (wrong cwd?)" >&2; exit 1; }

echo "ax5-drop-nss-defaults: BEFORE"
sed -n '/^DEFAULT_PACKAGES +=/,/^$/p' "$MK" | sed 's/^/    /'

grep -q 'kmod-qca-nss-drv' "$MK"       || { echo "Error: kmod-qca-nss-drv absent - refusing" >&2; exit 1; }
grep -q 'kmod-qca-nss-dp' "$MK"        || { echo "Error: kmod-qca-nss-dp absent - refusing" >&2; exit 1; }
grep -q '^DEFAULT_PACKAGES += ' "$MK"  || { echo "Error: header absent - refusing" >&2; exit 1; }

if grep -q 'AX5-PORT-DRIVER-KEPT' "$MK"; then
    echo "ax5-drop-nss-defaults: already patched"
    exit 0
fi

# Write the replacement block to a temp file, then splice it in with sed's
# line-range delete plus an r (read) command. This avoids any regex escaping
# of tabs/backslashes and needs no python.
BLOCK=$(mktemp)
{
    printf 'DEFAULT_PACKAGES += \\\n'
    printf '%s# AX5-PORT-DRIVER-KEPT: ethernet driver, never remove\n' "$TAB"
    printf '%skmod-qca-nss-dp kmod-qca-ssdk \\\n' "$TAB"
    printf '%s# AX5: NSS acceleration engine and ath11k removed on purpose (no WiFi,\n' "$TAB"
    printf '%s# pure software forwarding). The kmod-qca-nss-drv-* submodules,\n' "$TAB"
    printf '%s# kmod-qca-nss-ecm, kmod-nss-ifb and kmod-ath11k{,-ahb,-pci}\n' "$TAB"
    printf '%s# were dropped here.\n' "$TAB"
    printf '%sautocore automount cpufreq luci-app-cpufreq e2fsprogs f2fs-tools losetup luci uboot-envtools wpad-openssl \\\n' "$TAB"
    printf '%skmod-dsa kmod-dsa-qca8k kmod-phy-aquantia kmod-phy-qca83xx \\\n' "$TAB"
    printf '%skmod-fs-ext4 kmod-fs-f2fs kmod-gpio-button-hotplug kmod-leds-gpio kmod-leds-pwm \\\n' "$TAB"
    printf '%skmod-usb3 kmod-usb-dwc3 kmod-usb-dwc3-qcom\n' "$TAB"
} > "$BLOCK"

# Find the block bounds: from the DEFAULT_PACKAGES header to the last
# continuation line (a line ending in backslash).
START=$(grep -n '^DEFAULT_PACKAGES += ' "$MK" | head -1 | cut -d: -f1)
LAST=$(grep -n 'kmod-qca-nss-drv-wifi-meshmgr' "$MK" | head -1 | cut -d: -f1)

if [ -z "$START" ] || [ -z "$LAST" ] || [ "$LAST" -lt "$START" ]; then
    echo "Error: could not determine DEFAULT_PACKAGES block bounds" >&2
    rm -f "$BLOCK"; exit 1
fi
echo "ax5-drop-nss-defaults: block is lines $START..$LAST"

# Delete the old block, then read the new one in at the same position.
sed -i "${START},${LAST}d" "$MK"
sed -i "$((START-1))r $BLOCK" "$MK"
rm -f "$BLOCK"

echo "ax5-drop-nss-defaults: AFTER"
sed -n '/^DEFAULT_PACKAGES +=/,/^$/p' "$MK" | sed 's/^/    /'

# Verify.
# Verify against non-comment lines only (the replacement block documents the
# removed packages in comments, which would otherwise trip these greps).
NONCOMMENT=$(mktemp)
grep -vE '^[[:space:]]*#' "$MK" > "$NONCOMMENT"
grep -qE 'kmod-qca-nss-drv([[:space:]\\]|$)' "$NONCOMMENT" && { rm -f "$NONCOMMENT"; echo "Error: drv* still present" >&2; exit 1; }
grep -q 'kmod-qca-nss-ecm'  "$NONCOMMENT" && { rm -f "$NONCOMMENT"; echo "Error: ecm still present" >&2; exit 1; }
grep -q 'kmod-nss-ifb'      "$NONCOMMENT" && { rm -f "$NONCOMMENT"; echo "Error: nss-ifb still present" >&2; exit 1; }
grep -q 'kmod-ath11k'       "$NONCOMMENT" && { rm -f "$NONCOMMENT"; echo "Error: ath11k still present" >&2; exit 1; }
rm -f "$NONCOMMENT"
grep -q 'kmod-qca-nss-dp'   "$MK" || { echo "Error: LOST kmod-qca-nss-dp!" >&2; exit 1; }
grep -q 'kmod-qca-ssdk'     "$MK" || { echo "Error: LOST kmod-qca-ssdk" >&2; exit 1; }

echo "ax5-drop-nss-defaults: OK - NSS engine + ath11k dropped, port driver kept"
