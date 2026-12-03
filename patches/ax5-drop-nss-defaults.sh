#!/bin/bash
# ax5-drop-nss-defaults.sh
#
# Removes the NSS/ath11k defaults from the ipq60xx target so the NSS
# acceleration engine is genuinely absent from the image.
#
# Why editing the config file is not enough:
#   target/linux/qualcommax/ipq60xx/target.mk contains
#       DEFAULT_PACKAGES += ath11k-firmware-ipq6018 nss-firmware-ipq60xx kmod-qca-nss-crypto
#   These become CONFIG_DEFAULT_<pkg>=y plus CONFIG_MODULE_DEFAULT_<pkg>=y in
#   the generated .config, and DEFAULT_PACKAGES has higher priority than a
#   user's "# CONFIG_PACKAGE_x is not set". So dropping nss-firmware-ipq60xx
#   from the package list alone leaves the whole chain in place:
#       ath11k present -> CONFIG_ATH11K_NSS_SUPPORT=y (Kconfig default)
#       -> CONFIG_PACKAGE_MAC80211_NSS_SUPPORT=y
#       -> DEPENDS kmod-qca-nss-drv -> 20 x kmod-qca-nss-drv-* + kmod-qca-nss-ecm
#
# What is removed and what stays:
#   REMOVED from DEFAULT_PACKAGES: ath11k-firmware-ipq6018,
#     nss-firmware-ipq60xx, kmod-qca-nss-crypto
#   KEPT: kmod-qca-nss-dp and kmod-qca-ssdk. These are NOT in DEFAULT_PACKAGES;
#     they are the on-board ethernet driver (qca-nss-dp.ko, "NSS dataplane
#     ethernet driver") that manages dp1/dp2/dp3/wan in ipq6018-ess.dtsi.
#     Removing them makes every LAN and WAN interface disappear.
#
# Idempotent; refuses to run if the expected line is not found verbatim.

set -e

TARGET_MK="target/linux/qualcommax/ipq60xx/target.mk"

[ -f "$TARGET_MK" ] || { echo "Error: $TARGET_MK not found (wrong cwd?)" >&2; exit 1; }

ORIG_LINE='DEFAULT_PACKAGES += ath11k-firmware-ipq6018 nss-firmware-ipq60xx kmod-qca-nss-crypto'

echo "ax5-drop-nss-defaults: before"
grep -n 'DEFAULT_PACKAGES' "$TARGET_MK" | sed 's/^/    /'

if ! grep -qF "$ORIG_LINE" "$TARGET_MK"; then
    if grep -q '^DEFAULT_PACKAGES *+=' "$TARGET_MK" && ! grep -q 'ath11k-firmware-ipq6018' "$TARGET_MK"; then
        echo "ax5-drop-nss-defaults: already trimmed, nothing to do"
        exit 0
    fi
    echo "Error: expected DEFAULT_PACKAGES line not found in $TARGET_MK" >&2
    echo "       Upstream probably changed it; refusing to guess." >&2
    exit 1
fi

# Replace with an explicitly empty append plus a comment, so the intent is
# visible in the tree and a future diff shows what was changed.
sed -i "s|^${ORIG_LINE}|# AX5: NSS acceleration engine and ath11k dropped on purpose (no WiFi,\n# pure software forwarding). kmod-qca-nss-dp + kmod-qca-ssdk are the\n# ethernet driver and stay enabled via the config, not via DEFAULT_PACKAGES.\nDEFAULT_PACKAGES +=|" "$TARGET_MK"

echo "ax5-drop-nss-defaults: after"
grep -n -A2 'AX5: NSS acceleration' "$TARGET_MK" | sed 's/^/    /'

grep -q 'ath11k-firmware-ipq6018' "$TARGET_MK" && {
    echo "Error: ath11k-firmware-ipq6018 still present after patch" >&2; exit 1; }
echo "ax5-drop-nss-defaults: DEFAULT_PACKAGES trimmed OK"
