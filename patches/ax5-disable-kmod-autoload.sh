#!/bin/bash
# AX5 RAM 优化：从源头禁止 kmod 生成 /etc/modules.d 加载项
#
# 原理（verified against LiBwrt/LibWrt 25.12-nss）：
#   include/kernel.mk L183-190
#     define ModuleAutoLoad
#       $(if $(5), \
#         mkdir -p $(2)/etc/modules.d; \
#         ($(foreach mod,$(5), echo "$(mod)...")) > $(2)/etc/modules.d/$(3)$(1); \
#         $(if $(4), ln -sf ../modules.d/$(3)$(1) $(2)/etc/modules-boot.d/;))
#     endef
#   → 只要把 KernelPackage 里的 AUTOLOAD 行清空，包内就不会生成 modules.d 文件，
#     模块完全不加载；需要时内核 request_module 仍会 modprobe 拉起（按需加载保留）。
#
# 这比"注释 modules.d 文件"更彻底：不生成 → 开机根本不加载。
# 也比 config 删包安全：不触碰依赖树，不会 unsatisfied dependencies。
#
# 实测文件名规则（package/kernel/linux/modules/*.mk）：
#   fs.mk    AUTOLOAD:=$(call AutoLoad,30,btrfs,1)   -> 30-fs-btrfs
#   fs.mk    AUTOLOAD:=$(call AutoLoad,30,exfat,1)   -> 30-fs-exfat
#   fs.mk    AUTOLOAD:=$(call AutoLoad,30,f2fs,1)    -> 30-fs-f2fs
#   fs.mk    AUTOLOAD:=$(call AutoLoad,30,fat vfat,1)-> 30-fs-vfat
#   fs.mk    AUTOLOAD:=$(call AutoLoad,40,msdos)     -> 40-fs-msdos
#   fs.mk    AUTOLOAD:=$(call AutoLoad,80,ntfs3)     -> 80-fs-ntfs3
#   nls.mk   AUTOLOAD:=$(call AutoLoad,25,nls_cp932 nls_euc-jp) -> 25-nls-cp932
#   nls.mk   AUTOLOAD:=$(call AutoLoad,25,nls_cp950) -> 25-nls-cp950
#   nls.mk   AUTOLOAD:=$(call AutoLoad,25,nls_iso8859-1) -> 25-nls-iso8859-1
#   crypto.mk AUTOLOAD:=$(call AutoLoad,09,blake2b_generic) -> 09-crypto-blake2b
#   lib.mk   AUTOLOAD:=$(call AutoProbe,raid6_pq)    -> lib-raid6  (AutoProbe=前缀空)
#   lib.mk   AUTOLOAD:=$(call AutoProbe,xor-neon xor)-> lib-xor
#
# 严禁触碰（内核 used_by 实测，动了下场见清单第 2 节）：
#   bonding / vxlan / pptp / mpp_mppe / crypto_user / arc4
#   → 这些被 ecm、qca_nss_pppoe、qca_nss_lag_mgr、qca_nss_bridge_mgr、ppp 持有

set -u
MODDIR="package/kernel/linux/modules"

[ -d "$MODDIR" ] || { echo "Error: $MODDIR not found (wrong workdir?)" >&2; exit 1; }

ax5_disable_autoload() {
    local file="$1" pkg="$2"
    local f="$MODDIR/$file"
    [ -f "$f" ] || { echo "Error: $f missing" >&2; return 1; }

    # 只在该 KernelPackage 块内把 AUTOLOAD 行替换为空 AUTOLOAD:=
    # 用 awk 精确定位 define KernelPackage/<pkg> ... endef 区间
    awk -v pkg="$pkg" '
        /^define KernelPackage\// {
            inblk = ($0 ~ ("KernelPackage/" pkg "$")) ? 1 : 0
        }
        inblk && /^[[:space:]]*AUTOLOAD[[:space:]]*:?=/ {
            print "  AUTOLOAD:="
            next
        }
        { print }
    ' "$f" > "$f.new" && mv "$f.new" "$f"

    # 自校验：该块内必须已无 AutoLoad
    if awk -v pkg="$pkg" '
        /^define KernelPackage\// { inblk = ($0 ~ ("KernelPackage/" pkg "$")) ? 1 : 0 }
        inblk && /AutoLoad|AutoProbe/ { found=1 }
        END { exit(found ? 0 : 1) }
    ' "$f"; then
        echo "Error: AUTOLOAD still present in $file ($pkg)" >&2
        return 1
    fi
    echo "  disabled: $file ($pkg)"
}

echo "AX5: disabling kmod autoload at source"
# ---- 文件系统 ----
ax5_disable_autoload fs.mk     fs-btrfs
ax5_disable_autoload fs.mk     fs-exfat
ax5_disable_autoload fs.mk     fs-f2fs
ax5_disable_autoload fs.mk     fs-vfat
ax5_disable_autoload fs.mk     fs-msdos
ax5_disable_autoload fs.mk     fs-ntfs3
# ---- NLS 代码页 ----
ax5_disable_autoload nls.mk    nls-cp932
ax5_disable_autoload nls.mk    nls-cp950
ax5_disable_autoload nls.mk    nls-iso8859-1
# ---- crypto ----
ax5_disable_autoload crypto.mk crypto-blake2b
ax5_disable_autoload crypto.mk crypto-xxhash
# ---- lib ----
ax5_disable_autoload lib.mk    lib-raid6
ax5_disable_autoload lib.mk    lib-xor
# ---- USB：AX5 的 DTS(ipq6000-xiaomi.dtsi) 中无任何 usb/dwc3/xhci 节点，
#      硬件层面不存在 USB 控制器。实测 usb.mk 中的 AUTOLOAD 行：
#        L20  AUTOLOAD:=$(call AutoLoad,20,usb-common,1)      -> KernelPackage/usb-common
#        L31  AUTOLOAD:=$(call AutoLoad,20,usbcore,1)         -> KernelPackage/usb-core
#        L552 AUTOLOAD:=$(call AutoLoad,54,dwc3,1)            -> KernelPackage/usb-dwc3
#        L585 AUTOLOAD:=$(call AutoLoad,53,dwc3-qcom,1)       -> KernelPackage/usb-dwc3-qcom
#        L1876 AUTOLOAD:=$(call AutoLoad,54,$(XHCI_AUTOLOAD),1) -> KernelPackage/usb3
#        L1925 AUTOLOAD:=$(call AutoLoad,54,xhci-hcd,1)       -> KernelPackage/usb-xhci-hcd
#      usb-core 只被 usb.mk 内部引用，NSS/交换机/PPP 均不依赖它。
# ----
ax5_disable_autoload usb.mk    usb-common
ax5_disable_autoload usb.mk    usb-core
ax5_disable_autoload usb.mk    usb-dwc3
ax5_disable_autoload usb.mk    usb-dwc3-qcom
ax5_disable_autoload usb.mk    usb3
ax5_disable_autoload usb.mk    usb-xhci-hcd

echo "AX5: kmod autoload disabled (19 packages)"
