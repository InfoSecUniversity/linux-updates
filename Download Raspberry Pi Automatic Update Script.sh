#!/usr/bin/env bash
set -euo pipefail

# Weekly Debian 13 / Raspberry Pi APT maintenance, Monday 07:30 local time.
# Reboot at the end of the maintenance job, even if users are logged in.
if (( EUID != 0 )); then echo 'Run with sudo.' >&2; exit 1; fi
if ! command -v apt-get >/dev/null || ! command -v systemctl >/dev/null; then
  echo 'This script requires APT and systemd.' >&2; exit 1
fi
if [[ "$(. /etc/os-release; echo "${VERSION_CODENAME:-}")" != trixie ]]; then
  echo 'This configuration was prepared for Debian 13 (trixie). Aborting.' >&2; exit 1
fi

stamp=$(date +%Y%m%d-%H%M%S)
backup="/root/pi-weekly-update-backup-$stamp"
mkdir -p "$backup"
for f in /etc/apt/apt.conf.d/20auto-upgrades /etc/apt/apt.conf.d/50unattended-upgrades /etc/apt/apt.conf.d/52pi-weekly-origins /etc/systemd/system/pi-weekly-updates.service /etc/systemd/system/pi-weekly-updates.timer /usr/local/sbin/pi-weekly-updates; do
  if [[ -f "$f" ]]; then mkdir -p "$backup$(dirname "$f")"; cp -a "$f" "$backup$f"; fi
done
printf 'Backups: %s\n' "$backup"

# Avoid conflicts with daily unattended upgrades; retain APT package-list updates.
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'APTCONF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Download-Upgradeable-Packages "0";
APT::Periodic::Unattended-Upgrade "0";
APT::Periodic::AutocleanInterval "7";
APTCONF

# Dedicated override avoids rewriting the distro-maintained 50unattended-upgrades.
# Debian stable, security, stable-updates, and Raspberry Pi Foundation.
cat > /etc/apt/apt.conf.d/52pi-weekly-origins <<'APTCONF'
Unattended-Upgrade::Origins-Pattern {
  "origin=Debian,codename=trixie,label=Debian";
  "origin=Debian,codename=trixie-security,label=Debian-Security";
  "origin=Debian,codename=trixie-updates";
  "origin=Raspberry Pi Foundation,codename=trixie";
};
Unattended-Upgrade::Automatic-Reboot "false";
APTCONF

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y unattended-upgrades

cat > /usr/local/sbin/pi-weekly-updates <<'RUNNER'
#!/usr/bin/env bash
set -euo pipefail
exec 9>/run/pi-weekly-updates.lock
flock -n 9 || exit 0
export DEBIAN_FRONTEND=noninteractive
logger -t pi-weekly-updates 'Starting Monday maintenance'
apt-get update
# Installs eligible packages from the explicitly allowed origins.
unattended-upgrade -v
apt-get autoclean -y
logger -t pi-weekly-updates 'Maintenance completed; initiating scheduled reboot'
# Explicit reboot is intentional, including when users are logged in.
systemctl reboot
RUNNER
chmod 0755 /usr/local/sbin/pi-weekly-updates

cat > /etc/systemd/system/pi-weekly-updates.service <<'SERVICE'
[Unit]
Description=Weekly Raspberry Pi security and OS package maintenance
Wants=network-online.target
After=network-online.target
ConditionACPower=true

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/pi-weekly-updates
TimeoutStartSec=3h
SERVICE
# Raspberry Pis may not expose an AC-power state; remove ConditionACPower.
sed -i '/^ConditionACPower=true$/d' /etc/systemd/system/pi-weekly-updates.service

cat > /etc/systemd/system/pi-weekly-updates.timer <<'TIMER'
[Unit]
Description=Run Raspberry Pi package maintenance Mondays at 07:30

[Timer]
OnCalendar=Mon *-*-* 07:30:00
Persistent=false
AccuracySec=1min
RandomizedDelaySec=0
Unit=pi-weekly-updates.service

[Install]
WantedBy=timers.target
TIMER

systemctl daemon-reload
systemctl disable --now apt-daily-upgrade.timer 2>/dev/null || true
systemctl enable --now pi-weekly-updates.timer
printf '\nConfigured weekly maintenance. Timer:\n'
systemctl list-timers --all pi-weekly-updates.timer --no-pager
printf '\nCurrent timezone: '; timedatectl show -p Timezone --value
printf '\nNOTE: 07:30 is the START time; reboot occurs AFTER updates finish.\n'
printf 'NOTE: APT daily package-list refresh may still occur; installs are Monday only.\n'
