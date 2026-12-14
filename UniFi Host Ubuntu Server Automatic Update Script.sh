#!/usr/bin/env bash
set -Eeuo pipefail
# One-time installer for Ubuntu Server; Monday 07:30 server-local time.
if (( EUID != 0 )); then echo 'Run with sudo.' >&2; exit 1; fi
. /etc/os-release
[[ "${ID:-}" == ubuntu ]] || { echo 'Ubuntu required.' >&2; exit 1; }
for c in apt-get systemctl flock logger; do command -v "$c" >/dev/null || exit 1; done
base=ubuntu-weekly-os-firmware
backup="/root/${base}-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$backup"
for f in /usr/local/sbin/$base /etc/systemd/system/$base.service /etc/systemd/system/$base.timer /etc/apt/apt.conf.d/20auto-upgrades; do
  if [[ -f "$f" ]]; then mkdir -p "$backup$(dirname "$f")"; cp -a "$f" "$backup$f"; fi
done
cat > /usr/local/sbin/$base <<'RUNNER'
#!/usr/bin/env bash
set -Eeuo pipefail
exec 9>/run/ubuntu-weekly-os-firmware.lock
flock -n 9 || exit 0
export DEBIAN_FRONTEND=noninteractive
log() { echo "$(date -Is) $*"; logger -t ubuntu-weekly-os-firmware -- "$*"; }
trap 'rc=$?; log "Maintenance failed (exit $rc); reboot skipped"' ERR
log 'Starting Monday Ubuntu OS and firmware updates'
apt-get update
apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" full-upgrade
# Install fwupd when available. Firmware updates require supported hardware and LVFS metadata.
if ! command -v fwupdmgr >/dev/null 2>&1; then
  apt-get install -y fwupd
fi
log 'Refreshing firmware metadata'
fwupdmgr refresh --force
log 'Installing available supported device firmware updates'
fwupdmgr update --assume-yes
apt-get -y autoclean
log 'OS and firmware maintenance completed; rebooting'
systemctl reboot
RUNNER
chmod 0755 /usr/local/sbin/$base
cat > /etc/systemd/system/$base.service <<'SERVICE'
[Unit]
Description=Monday Ubuntu Server security, non-security and firmware updates
Wants=network-online.target
After=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/ubuntu-weekly-os-firmware
TimeoutStartSec=4h
SERVICE
cat > /etc/systemd/system/$base.timer <<'TIMER'
[Unit]
Description=Ubuntu OS and firmware updates Monday 07:30
[Timer]
OnCalendar=Mon *-*-* 07:30:00
Persistent=false
AccuracySec=1min
RandomizedDelaySec=0
Unit=ubuntu-weekly-os-firmware.service
[Install]
WantedBy=timers.target
TIMER
systemctl daemon-reload
systemctl enable --now $base.timer
printf '\nBackup: %s\n' "$backup"
systemctl list-timers --all "$base.timer" --no-pager
printf 'Timezone: '; timedatectl show -p Timezone --value
printf 'NOTE: Ubuntu unattended-upgrade settings are unchanged; other update jobs may run separately.\n'
printf 'NOTE: firmware updates require fwupd-compatible devices; some need power or physical confirmation.\n'
