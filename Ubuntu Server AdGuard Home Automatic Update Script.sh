#!/usr/bin/env bash
set -Eeuo pipefail
# Run once with sudo on Ubuntu Server using systemd and native AdGuard Home.
if (( EUID != 0 )); then echo 'Run with sudo.' >&2; exit 1; fi
. /etc/os-release
if [[ "${ID:-}" != ubuntu ]]; then echo 'This installer requires Ubuntu Server.' >&2; exit 1; fi
for cmd in apt-get systemctl flock logger timedatectl; do
  command -v "$cmd" >/dev/null || { echo "Missing command: $cmd" >&2; exit 1; }
done
backup="/root/ubuntu-adguard-update-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$backup"
for f in /usr/local/sbin/ubuntu-adguard-weekly-updates /etc/systemd/system/ubuntu-adguard-weekly-updates.service /etc/systemd/system/ubuntu-adguard-weekly-updates.timer; do
  if [[ -f "$f" ]]; then mkdir -p "$backup$(dirname "$f")"; cp -a "$f" "$backup$f"; fi
done
cat > /usr/local/sbin/ubuntu-adguard-weekly-updates <<'RUNNER'
#!/usr/bin/env bash
set -Eeuo pipefail
exec 9>/run/ubuntu-adguard-weekly-updates.lock
flock -n 9 || exit 0
export DEBIAN_FRONTEND=noninteractive
log() { echo "$(date -Is) $*"; logger -t ubuntu-adguard-weekly-updates -- "$*"; }
trap 'rc=$?; log "Maintenance failed (exit $rc); reboot skipped"' ERR
log 'Starting Ubuntu Server and AdGuard Home maintenance'
# All available updates from configured APT repositories, security and non-security.
apt-get update
apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" full-upgrade
apt-get -y autoclean
agh=''
for candidate in /opt/AdGuardHome/AdGuardHome /usr/local/bin/AdGuardHome /usr/bin/AdGuardHome; do
  if [[ -x "$candidate" ]]; then agh="$candidate"; break; fi
done
if [[ -z "$agh" ]]; then
  log 'Native AdGuard Home binary not found; update not performed. Check installation location or type.'
  exit 1
fi
log "Updating AdGuard Home via $agh"
"$agh" --update
log 'Maintenance successful; rebooting Ubuntu Server'
systemctl reboot
RUNNER
chmod 0755 /usr/local/sbin/ubuntu-adguard-weekly-updates
cat > /etc/systemd/system/ubuntu-adguard-weekly-updates.service <<'SERVICE'
[Unit]
Description=Weekly Ubuntu Server and AdGuard Home full updates
Wants=network-online.target
After=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/ubuntu-adguard-weekly-updates
TimeoutStartSec=3h
SERVICE
cat > /etc/systemd/system/ubuntu-adguard-weekly-updates.timer <<'TIMER'
[Unit]
Description=Tuesday 08:30 Ubuntu Server and AdGuard Home maintenance
[Timer]
OnCalendar=Tue *-*-* 08:30:00
Persistent=false
AccuracySec=1min
RandomizedDelaySec=0
Unit=ubuntu-adguard-weekly-updates.service
[Install]
WantedBy=timers.target
TIMER
systemctl daemon-reload
systemctl enable --now ubuntu-adguard-weekly-updates.timer
printf '\nBackup directory: %s\n' "$backup"
systemctl list-timers --all ubuntu-adguard-weekly-updates.timer --no-pager
printf 'Timezone: '; timedatectl show -p Timezone --value
printf 'Tuesday 08:30 local time; reboot after successful updates.\n'
printf 'Existing Ubuntu APT unattended-upgrade schedules are unchanged.\n'
