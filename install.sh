#!/usr/bin/env bash
# Installs balta-beep on a headless BALTA server: the program, the boot / shutdown / network / service / health hooks, the sudo rule that lets an ordinary
# user make a sound, and a daily self-update from GitHub. Safe to run again.
#
#   sudo bash install.sh [--user NAME] [--watch "unit1 unit2"] [--checks "CHECK ..."] [--status-file PATH] [--ssh-login] [--migrate-hive]
#   sudo bash install.sh --refresh        reinstall the program and the unit files, keep every setting (the daily updater does this)
#
#   --user NAME        who may make a sound without a password (default: the user who ran sudo)
#   --watch "a b"      systemd units that play svc-up / svc-down and get a tone in the boot report (shortcut for --checks "service:a service:b")
#   --checks "..."     the boot report checks, see the README (this replaces --watch's default)
#   --status-file P    a key=value file a program writes its state to, for status: / optional: checks
#   --ssh-login        also tick on every SSH login (off by default: automation logs in a lot)
#   --migrate-hive     this PC ran the old hive-beep: remove its units and hooks, keep its settings, leave a hive-beep link and rule for the Balta Hive
# Hear them all: sudo balta-beep demo      Read them: balta-beep help
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo bash install.sh"; exit 1; }
DIR="$(cd "$(dirname "$0")" && pwd)"
BIN=/usr/local/bin/balta-beep
CONF=/etc/balta-beep.conf
REFRESH=0; MIGRATE=0; SSHLOGIN=0; USER_=""; WATCH=""; CHECKS=""; STATUS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --refresh) REFRESH=1 ;; --migrate-hive) MIGRATE=1 ;; --ssh-login) SSHLOGIN=1 ;;
    --user) USER_=$2; shift ;; --watch) WATCH=$2; shift ;; --checks) CHECKS=$2; shift ;; --status-file) STATUS=$2; shift ;;
    *) echo "unknown option: $1"; exit 1 ;;
  esac
  shift
done

# ---- settings: what the command line says, else what an earlier install saved, else the old Hive file
saved() { [ -r "$CONF" ] && sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "$CONF" | tail -n 1 || true; }
[ -n "$USER_" ] || USER_=$(saved BEEP_USER)
[ -n "$USER_" ] || USER_=${SUDO_USER:-balta}
[ -n "$WATCH" ] || WATCH=$(saved BEEP_WATCH)
[ -n "$CHECKS" ] || CHECKS=$(saved BEEP_CHECKS)
[ -n "$STATUS" ] || STATUS=$(saved BEEP_STATUS_FILE)
if [ "$MIGRATE" = 1 ] && [ -r /etc/hive-beep.conf ]; then
  [ -n "$STATUS" ] || STATUS=$(sed -n 's/^HIVE_STATUS_FILE=//p' /etc/hive-beep.conf | tail -n 1)
fi
[ -n "$CHECKS" ] || for u in $WATCH; do CHECKS="$CHECKS service:$u"; done
CHECKS=${CHECKS# }

install -m 755 "$DIR/balta-beep" "$BIN"

# ---- the sudo rule: the user may run exactly this program (it only knows fixed sound names)
RULE="$USER_ ALL=(root) NOPASSWD: $BIN *"
[ "$MIGRATE" = 1 ] && RULE="$RULE
$USER_ ALL=(root) NOPASSWD: /usr/local/bin/hive-beep *"
[ "$REFRESH" = 1 ] && [ -f /etc/sudoers.d/balta-beep ] || {
  printf '%s\n' "$RULE" > /etc/sudoers.d/balta-beep; chmod 440 /etc/sudoers.d/balta-beep
  visudo -cq || { rm -f /etc/sudoers.d/balta-beep; echo "sudoers check failed, rule removed"; exit 1; }
}

# ---- the settings file
cat > "$CONF" <<C
# balta-beep settings (written by install.sh; edit and run: sudo bash install.sh --refresh)
BEEP_USER="$USER_"
BEEP_WATCH="$WATCH"
BEEP_CHECKS="$CHECKS"
BEEP_STATUS_FILE="$STATUS"
C

# ---- old hive-beep: remove its units and hooks (the same unit names would not clash, but the old ones play the old report)
if [ "$MIGRATE" = 1 ]; then
  systemctl disable --now hive-beep-health.timer hive-beep-boot.service hive-beep-shutdown.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/hive-beep-{boot,shutdown,health}.service /etc/systemd/system/hive-beep-health.timer \
        /etc/NetworkManager/dispatcher.d/90-hive-beep /etc/sudoers.d/hive-beep /etc/hive-beep.conf
  sed -i '/hive-beep ssh-login/d' /etc/pam.d/sshd 2>/dev/null || true
  ln -sf "$BIN" /usr/local/bin/hive-beep   # the Balta Hive still calls it by the old name until its code is updated
  [ -e /etc/hive-beep.mute ] && mv /etc/hive-beep.mute /etc/balta-beep.mute || true
fi

AFTER="multi-user.target network-online.target"
for u in $WATCH; do AFTER="$AFTER $u.service"; done
cat > /etc/systemd/system/balta-beep-boot.service <<U
[Unit]
Description=Sounds: started, then the status report
After=$AFTER
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=$BIN boot
# give the services a little time to come up, then say what is up (1 network, then one tone per check)
ExecStart=/bin/sleep 45
ExecStart=$BIN report
[Install]
WantedBy=multi-user.target
U
cat > /etc/systemd/system/balta-beep-shutdown.service <<U
[Unit]
Description=Sounds: shutting down
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/true
ExecStop=$BIN shutdown
[Install]
WantedBy=multi-user.target
U
cat > /etc/systemd/system/balta-beep-health.service <<U
[Unit]
Description=Sounds: warn about a full disk, low memory or heat
[Service]
Type=oneshot
ExecStart=$BIN health
U
cat > /etc/systemd/system/balta-beep-health.timer <<'U'
[Unit]
Description=Sounds: health check every 5 minutes
[Timer]
OnBootSec=5min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
U

# ---- watched services: a sound when they come up, and when they stop badly (the "+" runs these as root: the service user may not use the console)
for svc in $WATCH; do
  mkdir -p /etc/systemd/system/$svc.service.d
  cat > /etc/systemd/system/$svc.service.d/beep.conf <<U
[Service]
ExecStartPost=-+$BIN svc-up
ExecStopPost=-+/bin/sh -c 'case "\$SERVICE_RESULT" in success) ;; *) $BIN svc-down ;; esac'
U
done

# ---- network up / down
if [ -d /etc/NetworkManager/dispatcher.d ]; then
  cat > /etc/NetworkManager/dispatcher.d/90-balta-beep <<U
#!/bin/sh
case "\$2" in
  up)   case "\$1" in lo) ;; *) ( $BIN net-up & ) ;; esac ;;
  down) case "\$1" in lo) ;; *) ( $BIN net-down & ) ;; esac ;;
esac
exit 0
U
  chmod 755 /etc/NetworkManager/dispatcher.d/90-balta-beep
fi

# ---- optional: a tick on every SSH login
if [ "$SSHLOGIN" = 1 ] && ! grep -q balta-beep /etc/pam.d/sshd; then
  echo "session optional pam_exec.so quiet type=open_session $BIN ssh-login" >> /etc/pam.d/sshd
  echo "ssh-login tick: on"
fi

# ---- self-update: when the install came from a git checkout, pull it daily and reinstall (the settings are kept)
if [ -d "$DIR/.git" ]; then
  cat > /etc/systemd/system/balta-beep-update.service <<U
[Unit]
Description=Update balta-beep from GitHub
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'git -c safe.directory=$DIR -C $DIR pull --ff-only -q && bash $DIR/install.sh --refresh >/dev/null'
U
  cat > /etc/systemd/system/balta-beep-update.timer <<'U'
[Unit]
Description=Update balta-beep daily
[Timer]
OnBootSec=10min
OnCalendar=daily
RandomizedDelaySec=2h
[Install]
WantedBy=timers.target
U
  UPD=balta-beep-update.timer
fi

systemctl daemon-reload
systemctl enable balta-beep-boot.service balta-beep-shutdown.service balta-beep-health.timer ${UPD:-} >/dev/null 2>&1
systemctl start balta-beep-shutdown.service balta-beep-health.timer ${UPD:-} >/dev/null 2>&1 || true
# a refresh must not restart services; a first install or migration restarts watched ones only so their new hook applies at the next restart
echo "balta-beep installed for $USER_ (watching: ${WATCH:-nothing}). Hear them: sudo balta-beep demo   Legend: balta-beep help   Quiet hours: balta-beep mute"
