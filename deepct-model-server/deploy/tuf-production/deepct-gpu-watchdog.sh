#!/usr/bin/env bash
# DeepCT AI — Proactive GPU & Thunderbolt PCIe Health Watchdog
# Safe non-destructive monitor: keeps PCIe power/control=on and logs clear alerts
# to systemd journal if NVIDIA reports Xid 79 / Recovery Action: Reboot.
# NEVER reboots the laptop automatically.

set -u

TAG="deepct-gpu-watchdog"

# 1. Keep all NVIDIA GPUs and Intel Titan Ridge Thunderbolt bridges out of Runtime PM sleep
for dev in /sys/bus/pci/devices/*; do
    [ -f "$dev/vendor" ] || continue
    vendor=$(cat "$dev/vendor" 2>/dev/null || true)
    device=$(cat "$dev/device" 2>/dev/null || true)
    if [ "$vendor" = "0x10de" ] || { [ "$vendor" = "0x8086" ] && { [ "$device" = "0x15ef" ] || [ "$device" = "0xa76e" ]; }; }; then
        if [ -w "$dev/power/control" ]; then
            cur=$(cat "$dev/power/control" 2>/dev/null || true)
            if [ "$cur" != "on" ]; then
                echo "on" > "$dev/power/control" 2>/dev/null || true
                logger -t "$TAG" "Set power/control=on for PCI $(basename "$dev") (was: $cur)"
            fi
        fi
    fi
done

# 2. Inspect nvidia-smi health & recovery action
if ! command -v nvidia-smi >/dev/null 2>&1; then
    logger -t "$TAG" -p daemon.err "nvidia-smi tidak ditemukan!"
    exit 0
fi

OUT_L=$(nvidia-smi -L 2>&1 || true)
if echo "$OUT_L" | grep -qE "Unable to determine|Unknown Error|failed"; then
    logger -t "$TAG" -p daemon.err "ALERT: GPU hilang dari bus PCIe! Output: $OUT_L — Jalankan 'sudo /usr/local/bin/safe-reboot-linux.sh --confirm' saat siap."
fi

REC=$(nvidia-smi -q 2>/dev/null | grep -E "Product Name|GPU Recovery Action" || true)
if echo "$REC" | grep -qi "Reboot"; then
    logger -t "$TAG" -p daemon.err "ALERT: NVIDIA GPU Recovery Action = Reboot (Xid 154). CUDA terblokir hingga OS reboot terkendali."
fi

# 3. Check e-GPU PCIe link speed if present at 0000:04:00.0
if [ -f /sys/bus/pci/devices/0000:04:00.0/current_link_speed ]; then
    SPD=$(cat /sys/bus/pci/devices/0000:04:00.0/current_link_speed 2>/dev/null || true)
    if echo "$SPD" | grep -q "2.5 GT/s"; then
        logger -t "$TAG" -p daemon.warning "PERINGATAN: Link PCIe e-GPU 0000:04:00.0 turun ke $SPD (seharusnya 8.0 GT/s). Periksa kabel/enclosure Thunderbolt."
    fi
fi

exit 0
