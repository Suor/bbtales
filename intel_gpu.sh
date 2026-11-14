#!/bin/bash
# Runs a command that sees only the Intel GPU: opening an NVIDIA node wakes the dGPU from RTD3, which can hang it.
# Usage: intel_gpu.sh CMD...; BBTALES_NVIDIA=1 skips the masking (README).
GPU=()
if [ -z "$BBTALES_NVIDIA" ]; then
    # Node numbers change across boots: Intel's by vendor.
    GPU=(--tmpfs /dev/dri)
    for v in /sys/class/drm/*/device/vendor; do
        n=$(basename "$(dirname "$(dirname "$v")")")
        [[ $n =~ ^(card|renderD)[0-9]+$ && $(<"$v") = 0x8086 ]] && GPU+=(--dev-bind "/dev/dri/$n" "/dev/dri/$n")
    done
    for d in /dev/nvidia* /dev/nvidia-caps/*; do [ -c "$d" ] && GPU+=(--ro-bind /dev/null "$d"); done
    # Reading a PCI device's config space or link state resumes it too (Steam's GPU probe does); vendor and ids don't.
    for v in /sys/bus/pci/devices/*/vendor; do
        [ "$(<"$v")" = 0x10de ] || continue
        d=$(readlink -f "$(dirname "$v")") n=$(basename "$(dirname "$v")")
        [ -d "$d/drm" ] && GPU+=(--tmpfs "$d/drm")
        for f in "$d"/{config,{current,max}_link_{speed,width},resource*_resize} "/proc/bus/pci/${n:5:2}/${n:8}"; do
            [ -e "$f" ] && GPU+=(--ro-bind /dev/null "$f")
        done
    done
    [ -d /proc/driver/nvidia ] && GPU+=(--tmpfs /proc/driver/nvidia)
fi
[ ${#GPU[@]} -eq 0 ] && exec "$@"
command -v bwrap > /dev/null && exec bwrap --dev-bind / / --die-with-parent "${GPU[@]}" "$@"
# No bwrap: the loaders pointed at Intel and Mesa, which NVIDIA's libraries can still get around.
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/intel_icd.json VK_DRIVER_FILES=/usr/share/vulkan/icd.d/intel_icd.json \
    __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json __GLX_VENDOR_LIBRARY_NAME=mesa DRI_PRIME=0
exec "$@"
