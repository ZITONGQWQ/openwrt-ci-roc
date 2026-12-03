#!/bin/bash
# ax5-unlock-cpufreq.sh
#
# Unlocks the 1.608 GHz and 1.8 GHz CPU OPPs on IPQ6018/IPQ6000.
#
# Why the OPPs are hidden:
#   ipq6018-common.dtsi declares 8 OPPs. Six of them (864..1512 MHz) carry
#   opp-supported-hw = <0xf>, the last two carry <0x1>:
#
#       opp-1608000000 { opp-supported-hw = <0x1>; };
#       opp-1800000000 { opp-supported-hw = <0x1>; };
#
#   <0x1> = only fusing revision 0 is allowed. This board reports
#   "apc_corner: CPR fusing revision = 2", so both OPPs get filtered out and
#   scaling_max_freq stops at 1512000.
#
#   <0xf> = revisions 0..3 all allowed. Flipping the two values makes the
#   OPPs visible. This is a policy gate in the DT, not a silicon limit; the
#   fuse block already carries calibrated values for the STURBO corner
#   (900000 uV / quot 978), and CPR is closed-loop, so it regulates against
#   this chip's own fused data rather than a hardcoded voltage.
#
#   Risk is thermal, not electrical: AX5 has no fan. Expect 75-85 C at
#   1.8 GHz under 4-core load. Thermal throttling will pull it back if the
#   case cannot dissipate, which is why the default max is left at 1512 MHz
#   and the higher OPPs are only made *available*, not selected.
#
# The script is idempotent and fails loudly if the anchor is not exactly the
# shape we expect (2 occurrences of <0x1>, 6 of <0xf>).

set -e

DTSI="target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-common.dtsi"

[ -f "$DTSI" ] || { echo "Error: $DTSI not found (wrong cwd?)" >&2; exit 1; }

have_1=$(grep -c 'opp-supported-hw = <0x1>;' "$DTSI" || true)
have_f=$(grep -c 'opp-supported-hw = <0xf>;' "$DTSI" || true)

echo "ax5-unlock-cpufreq: before  <0x1>=$have_1  <0xf>=$have_f"

if [ "$have_1" = "0" ] && [ "$have_f" = "8" ]; then
    echo "ax5-unlock-cpufreq: already unlocked, nothing to do"
    exit 0
fi

if [ "$have_1" != "2" ] || [ "$have_f" != "6" ]; then
    echo "Error: unexpected OPP layout in $DTSI (want <0x1>=2 <0xf>=6)." >&2
    echo "       Refusing to patch; the upstream file probably changed." >&2
    exit 1
fi

sed -i 's/opp-supported-hw = <0x1>;/opp-supported-hw = <0xf>;/g' "$DTSI"

have_1b=$(grep -c 'opp-supported-hw = <0x1>;' "$DTSI" || true)
have_fb=$(grep -c 'opp-supported-hw = <0xf>;' "$DTSI" || true)
echo "ax5-unlock-cpufreq: after   <0x1>=$have_1b  <0xf>=$have_fb"

[ "$have_1b" = "0" ] || { echo "Error: patch did not apply cleanly" >&2; exit 1; }
[ "$have_fb" = "8" ] || { echo "Error: expected 8 x <0xf> after patch" >&2; exit 1; }

echo "ax5-unlock-cpufreq: 1608 MHz and 1800 MHz OPPs unlocked"
