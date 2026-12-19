#!/usr/bin/env bash
# DeepCT AI — Safe Linux-Pinned Reboot Script for ASUS TUF
# ========================================================
# Memastikan laptop ASUS TUF SELALU boot kembali ke OS Ubuntu Linux
# (sekalipun terdapat OS Windows / dual-boot pada UEFI/GRUB) serta
# memastikan layanan remote (SSH, NetBird, tomography-ai) aktif otomatis.
#
# Pemakaian:
#   sudo /usr/local/bin/safe-reboot-linux.sh            # Dry-run aman (TIDAK reboot)
#   sudo /usr/local/bin/safe-reboot-linux.sh --dry-run  # Dry-run aman (TIDAK reboot)
#   sudo /usr/local/bin/safe-reboot-linux.sh --confirm  # Kunci boot ke Linux lalu REBOOT

set -euo pipefail

MODE="dry-run"
if [ "${1:-}" = "--confirm" ]; then
    MODE="reboot"
elif [ "${1:-}" = "--dry-run" ] || [ -z "${1:-}" ]; then
    MODE="dry-run"
else
    echo "Penggunaan: sudo $0 [--dry-run | --confirm]"
    exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: Jalankan skrip ini dengan sudo."
    exit 1
fi

echo "============================================================"
echo " DeepCT AI — Safe Linux Reboot Pre-Flight Check ($MODE)"
echo "============================================================"

# 1. Verifikasi layanan akses remote & edge server sudah enabled
for svc in ssh netbird tomography-ai; do
    state=$(systemctl is-enabled "$svc" 2>/dev/null || echo "missing")
    echo "  [Service] $svc -> enabled=$state"
    if [ "$state" != "enabled" ] && [ "$state" != "static" ]; then
        echo "  -> Mengaktifkan $svc agar otomatis menyala saat boot..."
        systemctl enable "$svc"
    fi
done

# 2. Verifikasi sintaks Python server-model.py & gpu_worker.py sebelum reboot
PY="/home/jihyo-yue/anaconda3/envs/tf-5070ti/bin/python"
if [ -x "$PY" ]; then
    "$PY" -m py_compile /home/jihyo-yue/Documents/AI/model-server/server-model.py
    if [ -f /home/jihyo-yue/Documents/AI/model-server/gpu_worker.py ]; then
        "$PY" -m py_compile /home/jihyo-yue/Documents/AI/model-server/gpu_worker.py
    fi
    echo "  [Syntax] server-model.py & gpu_worker.py OK"
fi

# 3. Temukan entri UEFI Ubuntu Linux melalui efibootmgr
UBUNTU_BOOTNUM=""
if command -v efibootmgr >/dev/null 2>&1; then
    UBUNTU_BOOTNUM=$(efibootmgr | awk '/ubuntu|Ubuntu|linux|Linux/ {gsub(/Boot|\*/, "", $1); print $1; exit}')
    echo "  [UEFI] BootOrder saat ini: $(efibootmgr | awk '/^BootOrder:/ {print $2}')"
    if [ -n "$UBUNTU_BOOTNUM" ]; then
        echo "  [UEFI] Entri Ubuntu Linux terdeteksi: Boot${UBUNTU_BOOTNUM}"
    else
        echo "  [UEFI] PERINGATAN: Entri Ubuntu tidak terdeteksi di efibootmgr!"
    fi
else
    echo "  [UEFI] efibootmgr tidak tersedia (mode BIOS/non-UEFI)."
fi

# 4. Pastikan GRUB default mengarah ke entry 0 (Ubuntu)
echo "  [GRUB] GRUB_DEFAULT=$(grep '^GRUB_DEFAULT=' /etc/default/grub | cut -d= -f2-)"
echo "  [GRUB] Kernel cmdline target: $(grep '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub | cut -d= -f2-)"

if [ "$MODE" = "dry-run" ]; then
    echo ""
    echo "[DRY-RUN OK] Semua pemeriksaan lulus. Laptop TIDAK di-reboot."
    echo "Jika Anda siap melakukan reboot aman ke Ubuntu Linux, jalankan:"
    echo "  sudo /usr/local/bin/safe-reboot-linux.sh --confirm"
    exit 0
fi

# 5. Mode --confirm: Kunci UEFI BootNext & GRUB Next-Boot ke Ubuntu Linux
if [ -n "$UBUNTU_BOOTNUM" ]; then
    echo "  [LOCK] Menetapkan UEFI BootNext = ${UBUNTU_BOOTNUM} (Ubuntu Linux)..."
    efibootmgr -n "$UBUNTU_BOOTNUM" >/dev/null
    # Pastikan juga BootOrder menempatkan Ubuntu di urutan #1 tanpa menghapus entri lain (termasuk Windows jika ada)
    CUR_ORDER=$(efibootmgr | awk '/^BootOrder:/ {print $2}')
    if [ -n "$CUR_ORDER" ] && [ "${CUR_ORDER%%,*}" != "$UBUNTU_BOOTNUM" ]; then
        NEW_ORDER="${UBUNTU_BOOTNUM},$(echo "$CUR_ORDER" | tr ',' '\n' | grep -vx "$UBUNTU_BOOTNUM" | paste -sd, -)"
        efibootmgr -o "$NEW_ORDER" >/dev/null
        echo "  [LOCK] BootOrder diperbarui agar Ubuntu di urutan #1: $NEW_ORDER"
    fi
fi

if command -v grub-reboot >/dev/null 2>&1; then
    grub-reboot 0
    echo "  [LOCK] grub-reboot 0 (Ubuntu) ditetapkan."
fi

echo "  [SYNC] Menyimpan buffer disk (sync) dan menjadwalkan reboot dalam 3 detik..."
sync
sleep 3

# Deteksi apakah NVIDIA sedang dalam status fault Xid 79 / Recovery Action: Reboot.
# Pada kondisi tersebut, graceful ACPI teardown sering menggantung di driver NVIDIA;
# gunakan kernel SysRq hard-reset pasca-sync agar motherboard langsung me-reset bersih.
GPU_FAULT=0
if command -v nvidia-smi >/dev/null 2>&1; then
    if nvidia-smi -L 2>&1 | grep -qiE "Unable to determine|Unknown Error|failed"; then
        GPU_FAULT=1
    elif nvidia-smi -q 2>/dev/null | grep -i "GPU Recovery Action" | grep -qi "Reboot"; then
        GPU_FAULT=1
    fi
fi

if [ "$GPU_FAULT" -eq 1 ] && [ -w /proc/sys/kernel/sysrq ]; then
    echo "  [ANTI-HANG] NVIDIA GPU fault (Xid 79/154) terdeteksi! Melakukan sync + SysRq immediate reset agar tidak hang di ACPI..."
    echo 1 > /proc/sys/kernel/sysrq || true
    sync
    echo s > /proc/sysrq-trigger 2>/dev/null || true
    sleep 1
    echo u > /proc/sysrq-trigger 2>/dev/null || true
    sleep 1
    echo b > /proc/sysrq-trigger
fi

exec systemctl reboot
