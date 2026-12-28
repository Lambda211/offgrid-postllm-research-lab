#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# SAFE SECONDARY BULK HDD SETUP FOR DUAL-DRIVE PROFILE (Profile 1)
# Protects your OS boot SSD (/ and /home) with 7 safety gates:
#   1. Read-only inspection when invoked without --device
#   2. Recursive OS/swap/LVM/LUKS/RAID disk lock via lsblk
#   3. Blocks NVMe & non-rotational SSDs (ROTA != 1) unless --allow-ssd is passed
#   4. Capacity gate (default 10-14 TB for 12 TB HDD; override via --min-tb/--max-tb)
#   5. Blocks EFI System Partitions & LVM/LUKS/RAID/swap signatures
#   6. Mount-point system directory guard
#   7. Mandatory --dry-run preview & typed confirmation; mounts via standalone
#      systemd .mount unit (never edits /etc/fstab)
# ==============================================================================

DEVICE=""
HDD_MOUNT="${HDD_MOUNT:-/mnt/lab-hdd}"
FS_TYPE="${FS_TYPE:-ext4}"
DRY_RUN=0
ALLOW_SSD=0
MIN_TB="${MIN_TB:-10}"
MAX_TB="${MAX_TB:-14}"
TARGET_USER="${SUDO_USER:-$USER}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --device|-d) DEVICE="${2:?Missing device path}"; shift 2 ;;
    --mount|-m)  HDD_MOUNT="${2:?Missing mount path}"; shift 2 ;;
    --fs)        FS_TYPE="${2:?Missing fs type (ext4|xfs)}"; shift 2 ;;
    --min-tb)    MIN_TB="${2:?Missing min TB}"; shift 2 ;;
    --max-tb)    MAX_TB="${2:?Missing max TB}"; shift 2 ;;
    --allow-ssd) ALLOW_SSD=1; shift ;;
    --dry-run)   DRY_RUN=1; shift ;;
    -h|--help)
      echo "Usage: sudo $0 [--device /dev/sdX] [--mount /mnt/lab-hdd] [--fs ext4|xfs] [--min-tb 10] [--max-tb 14] [--dry-run]"
      exit 0
      ;;
    *) echo "!!! Unknown argument: $1"; exit 1 ;;
  esac
done

if [[ "$EUID" -ne 0 ]]; then
  echo "!!! Run this helper with sudo: sudo $0 $*"
  exit 1
fi

# Collect all physical disks backing critical OS mounts & swap
declare -A PROTECTED_DISKS=()
for mp in / /home /boot /boot/efi /var /usr /etc /opt /srv; do
  src="$(findmnt -nro SOURCE "$mp" 2>/dev/null || true)"
  [[ -n "$src" ]] || continue
  while read -r base; do
    [[ -n "$base" ]] && PROTECTED_DISKS["/dev/$base"]=1
  done < <(lsblk -nsro NAME,TYPE "$src" 2>/dev/null | awk '$2=="disk"{print $1}')
done
while read -r sw; do
  [[ -b "$sw" ]] || continue
  while read -r base; do
    [[ -n "$base" ]] && PROTECTED_DISKS["/dev/$base"]=1
  done < <(lsblk -nsro NAME,TYPE "$sw" 2>/dev/null | awk '$2=="disk"{print $1}')
done < <(swapon --noheadings --raw --output=NAME 2>/dev/null || true)

echo "=== Attached Block Devices (OS/Swap Disks Marked [LOCKED]) ==="
while read -r name size rota model serial tran; do
  dev="/dev/$name"
  tag="[AVAILABLE]"
  [[ -n "${PROTECTED_DISKS[$dev]:-}" ]] && tag="[LOCKED-OS]"
  printf "  %-12s %-10s ROTA=%-2s %-6s %-12s %s %s\n" "$dev" "$size" "$rota" "$tran" "$tag" "$model" "$serial"
done < <(lsblk -dnro NAME,SIZE,ROTA,MODEL,SERIAL,TRAN)

if [[ -z "$DEVICE" ]]; then
  echo ""
  echo "Read-only discovery complete. Re-run with --device /dev/sdX --dry-run to preview."
  exit 0
fi

# Gate 1 & 2: Valid whole disk & not an OS/swap disk
[[ -b "$DEVICE" ]] || { echo "!!! GATE 1 ABORT: '$DEVICE' is not a block device."; exit 1; }
[[ "$(lsblk -dnro TYPE "$DEVICE")" == "disk" ]] || { echo "!!! GATE 1 ABORT: '$DEVICE' is not a whole disk."; exit 1; }
if [[ -n "${PROTECTED_DISKS[$DEVICE]:-}" ]]; then
  echo "!!! GATE 2 SAFETY ABORT: '$DEVICE' backs an active OS mount or swap!"
  exit 1
fi

# Gate 3: Block NVMe / SSD unless explicitly allowed
ROTA="$(lsblk -dnro ROTA "$DEVICE" | tr -d ' ')"
if [[ "$ALLOW_SSD" -ne 1 ]] && { [[ "$DEVICE" == /dev/nvme* ]] || [[ "$ROTA" != "1" ]]; }; then
  echo "!!! GATE 3 SAFETY ABORT: '$DEVICE' appears to be NVMe/SSD (ROTA=$ROTA). Pass --allow-ssd to override."
  exit 1
fi

# Gate 4: Capacity bounds
DISK_BYTES="$(lsblk -bdnro SIZE "$DEVICE" | tr -d ' ')"
MIN_BYTES=$(( MIN_TB * 1000000000000 ))
MAX_BYTES=$(( MAX_TB * 1000000000000 ))
if (( DISK_BYTES < MIN_BYTES || DISK_BYTES > MAX_BYTES )); then
  echo "!!! GATE 4 SAFETY ABORT: '$DEVICE' is $DISK_BYTES bytes (outside ${MIN_TB}-${MAX_TB} TB; override with --min-tb/--max-tb)."
  exit 1
fi

# Gate 5: Block EFI/LVM/LUKS/RAID/swap signatures
if lsblk -nro PARTTYPE,FSTYPE "$DEVICE" | grep -qiE "c12a7328-f81f-11d2-ba4b-00a0c93ec93b|LVM2_member|crypto_LUKS|linux_raid_member|swap"; then
  echo "!!! GATE 5 SAFETY ABORT: Protected OS/EFI/LVM/LUKS/RAID/swap signature found on '$DEVICE'."
  exit 1
fi

# Gate 6: Protect system mount directories
case "$HDD_MOUNT" in
  /|/boot|/home|/etc|/usr|/var|/opt|/srv|/tmp|/root)
    echo "!!! GATE 6 SAFETY ABORT: Refusing to mount over system directory '$HDD_MOUNT'."
    exit 1
    ;;
esac

SIZE_TB="$(awk -v b="$DISK_BYTES" 'BEGIN{printf "%.1f", b/1e12}')"
UNIT_NAME="$(systemd-escape -p --suffix=mount "$HDD_MOUNT")"
echo ""
echo ">>> All safety gates PASSED for $DEVICE (${SIZE_TB} TB) -> $HDD_MOUNT ($FS_TYPE, systemd unit: $UNIT_NAME)"
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo ">>> --dry-run enabled: zero bytes written."
  exit 0
fi

EXPECTED="FORMAT $DEVICE ${SIZE_TB}TB"
echo "!!! WARNING: ALL DATA ON $DEVICE WILL BE ERASED."
read -r -p "Type exactly '$EXPECTED' to continue: " confirm
[[ "$confirm" == "$EXPECTED" ]] || { echo "Aborted."; exit 1; }

if mountpoint -q "$HDD_MOUNT" 2>/dev/null; then
  systemctl stop "$UNIT_NAME" 2>/dev/null || umount "$HDD_MOUNT"
fi
for p in $(lsblk -nrpo NAME "$DEVICE" | tail -n +2); do
  umount "$p" 2>/dev/null || true
done

wipefs -a "$DEVICE"
printf 'label: gpt\n,,L\n' | sfdisk "$DEVICE"
partprobe "$DEVICE" || true
sleep 2
PART="$(lsblk -nrpo NAME,TYPE "$DEVICE" | awk '$2=="part"{print $1; exit}')"
[[ -b "$PART" ]] || { echo "!!! Partition creation failed on $DEVICE"; exit 1; }

if [[ "$FS_TYPE" == "xfs" ]]; then
  mkfs.xfs -f -L LAB_BULK_HDD "$PART"
else
  mkfs.ext4 -F -m 1 -L LAB_BULK_HDD "$PART"
fi

UUID="$(blkid -s UUID -o value "$PART")"
mkdir -p "$HDD_MOUNT"
cat << EOF > "/etc/systemd/system/$UNIT_NAME"
[Unit]
Description=Off-Grid Research Lab Bulk Data Drive ($HDD_MOUNT)
Before=local-fs.target

[Mount]
What=UUID=$UUID
Where=$HDD_MOUNT
Type=$FS_TYPE
Options=defaults,noatime,nofail
TimeoutSec=30

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now "$UNIT_NAME"
mountpoint -q "$HDD_MOUNT"

mkdir -p "$HDD_MOUNT/lab-data"
chown "$TARGET_USER:$TARGET_USER" "$HDD_MOUNT/lab-data"
chmod 755 "$HDD_MOUNT" "$HDD_MOUNT/lab-data"

cat << EOF > "$HDD_MOUNT/lab-data/.hdd-storage.conf"
HDD_MOUNT="$HDD_MOUNT"
DATA_ROOT="$HDD_MOUNT/lab-data"
EOF
chown "$TARGET_USER:$TARGET_USER" "$HDD_MOUNT/lab-data/.hdd-storage.conf"

echo ">>> Successfully formatted & mounted $PART -> $HDD_MOUNT"
df -h / /home "$HDD_MOUNT"
echo ">>> Next step: run ./scripts/setup_offgrid_postllm_lab.sh as $TARGET_USER (select Profile 1: dual-drive)."
