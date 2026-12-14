#!/usr/bin/env bash
set -euo pipefail
# Installer: run once with sudo. Assumes Debian/Raspberry Pi OS with systemd
# and a native AdGuard Home installation (not Docker or Snap).
if (( EUID != 0 )); then echo 'Run with sudo.' >&2; exit 1; fi
for cmd in apt-get systemctl flock; do command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 1; }; done
backup="/root/pi-adguard-update-setup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$backup"
for f in /usr/local/sbin/pi-weekly-updates /etc/systemd/system/pi-weekly-updates.service /etc/systemd/system/pi-weekly-updates.timer; do
  if [[ -f "$f" ]]; then mkdir -p "$backup$(dirname "$f")"; cp -a "$f" "$backup$f"; fi
done
cat > /usr/local/sbin/pi-weekly-updates <<'RUNNER'
#!/usr/bin/env bash
set -Eeuo pipefail
exec 9>/run/pi-weekly-updates.lock
flock -n 9 || exit 0
export DEBIAN_FRONTEND=noninteractive
log() { echo "$(date -Is) $*"; logger -t pi-weekly-updates -- "$*"; }
trap 'rc=$?; log "Maintenance failed (exit $rc); reboot skipped"' ERR
log 'Starting Tuesday OS and AdGuard Home maintenance'
# All configured APT repositories, security and non-security packages.
apt-get update
apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" full-upgrade
apt-get -y autoclean
# Native AdGuard Home installations only. Do not silently skip a missing binary.
agh=''
for candidate in /opt/AdGuardHome/AdGuardHome /usr/local/bin/AdGuardHome /usr/bin/AdGuardHome; do
  if [[ -x "$candidate" ]]; then agh="$candidate"; break; fi
done
if [[ -z "$agh" ]]; then
  log 'AdGuard Home binary not found in standard locations; check installation type/path'
  exit 1
fi
log "Updating AdGuard Home using $agh"
"$agh" --update
log 'Updates completed; rebooting to apply OS changes'
systemctl reboot
RUNNER
chmod 0755 /usr/local/sbin/pi-weekly-updates
cat > /etc/systemd/system/pi-weekly-updates.service <<'SERVICE'
[Unit]
Description=Weekly Raspberry Pi OS and AdGuard Home updates
Wants=network-online.target
After=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/pi-weekly-updates
TimeoutStartSec=3h
SERVICE
cat > /etc/systemd/system/pi-weekly-updates.timer <<'TIMER'
[Unit]
Description=Tuesday 07:30 Raspberry Pi and AdGuard Home updates
[Timer]
OnCalendar=Tue *-*-* 07:30:00
Persistent=false
AccuracySec=1min
RandomizedDelaySec=0
Unit=pi-weekly-updates.service
[Install]
WantedBy=timers.target
TIMER
systemctl daemon-reload
systemctl enable --now pi-weekly-updates.timer
printf '\nBackup: %s\n' "$backup"
systemctl list-timers --all pi-weekly-updates.timer --no-pager
printf 'Timezone: '; timedatectl show -p Timezone --value
printf 'Updates start Tuesday at 07:30 local time. Reboot occurs after successful updates.\n'
printf 'Note: existing automatic APT update timers are not modified.\n'
