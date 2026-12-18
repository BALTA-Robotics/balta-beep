#!/bin/sh
# Tests of balta-beep without root, a console or systemd: the console is a file, sleeping is skipped, and systemctl / curl / ip / ping are fakes.
#   sh test/beep.test.sh
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
BEEP="$PWD/balta-beep"
mkdir "$T/bin"
cat > "$T/bin/systemctl" <<'F'
#!/bin/sh
# systemctl is-active --quiet UNIT : active only for the units listed in $ACTIVE
[ "$1" = is-active ] || exit 0
for u in $ACTIVE; do [ "$u" = "$3" ] && exit 0; done; exit 3
F
cat > "$T/bin/curl" <<'F'
#!/bin/sh
case "$*" in *"$URL_OK"*) exit 0 ;; esac; exit 22
F
printf '#!/bin/sh\necho "default via 10.0.0.1 dev eth0"\n' > "$T/bin/ip"
cat > "$T/bin/ping" <<'F'
#!/bin/sh
[ -z "$NO_NET" ]
F
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" BALTA_BEEP_NOROOT=1 BALTA_BEEP_SLEEP=true BALTA_BEEP_STATE="$T/state" BALTA_BEEP_TTY="$T/tty" BALTA_BEEP_MUTE="$T/mute" BALTA_BEEP_CONF="$T/none.conf"

fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (expected '$3', got '$2')"; fail=1; fi; }
# every sound ends with one "restore the normal pitch" sequence, which is not a note: it is left out of the counts
all() { grep -o '\[10;[0-9]*\]' "$T/tty" 2>/dev/null; }
tones() { c=$(all | wc -l | tr -d ' '); [ "$c" -gt 0 ] && echo $((c - 1)) || echo 0; }
lastnote() { all | tail -n 2 | head -n 1; }
# the closing chime of a report: 2 notes (good) or 3 notes (bad); a report is: 1 network + N checks + closing
reset() { rm -rf "$T/state" "$T/tty"; : > "$T/tty"; }

# ---- legend and unknown events
sh "$BEEP" help | grep -q "Rising = good" ; check "help prints the legend" $? 0
sh "$BEEP" nonsense >/dev/null 2>&1; check "an unknown event is an error (exit 2)" $? 2
reset; sh "$BEEP" boot; check "boot plays four notes" "$(tones)" 4
reset; sh "$BEEP" tick; check "a plain tick plays one note" "$(tones)" 1

# ---- mute: only urgent sounds
reset; sh "$BEEP" mute >/dev/null; sh "$BEEP" net-up; check "muted: a normal sound is silent" "$(tones)" 0
reset; sh "$BEEP" svc-down; check "muted: a service down still plays" "$(tones)" 3
sh "$BEEP" unmute >/dev/null; reset; sh "$BEEP" net-up; check "unmuted: it plays again" "$(tones)" 2

# ---- the same sound is not repeated within the cooldown (a flapping link)
reset; BALTA_BEEP_COOLDOWN=60 sh "$BEEP" net-down; BALTA_BEEP_COOLDOWN=60 sh "$BEEP" net-down; check "a repeated sound inside the cooldown is skipped" "$(tones)" 2

# ---- the report: 1 network tone + one per check + 2 or 3 closing notes
reset; ACTIVE="" sh "$BEEP" report; check "report with no checks: network + good chime" "$(tones)" 3
reset; NO_NET=1 sh "$BEEP" report; check "report with the network down: network + bad chime" "$(tones)" 4
printf 'BEEP_CHECKS="service:web service:db"\n' > "$T/c1.conf"
reset; BALTA_BEEP_CONF="$T/c1.conf" ACTIVE="web db" sh "$BEEP" report; check "two services up: 1 + 2 + good chime" "$(tones)" 5
reset; BALTA_BEEP_CONF="$T/c1.conf" ACTIVE="web" sh "$BEEP" report; check "one service down: 1 + 2 + bad chime" "$(tones)" 6
# the last tone of the chime: a good report ends on a high note (1047 Hz), a bad one on a low note (349 Hz)
reset; BALTA_BEEP_CONF="$T/c1.conf" ACTIVE="web db" sh "$BEEP" report; check "all ok ends on the high note" "$(lastnote)" "[10;1047]"
reset; BALTA_BEEP_CONF="$T/c1.conf" ACTIVE="web" sh "$BEEP" report; check "something down ends on the low note" "$(lastnote)" "[10;349]"

# ---- combined conditions, urls, status files
printf 'BEEP_CHECKS="service:ai+url:http://x/ok"\n' > "$T/c2.conf"
reset; URL_OK="http://x/ok" BALTA_BEEP_CONF="$T/c2.conf" ACTIVE="ai" sh "$BEEP" report; check "service+url both fine: 1 + 1 + good chime" "$(tones)" 4
reset; URL_OK="nothing" BALTA_BEEP_CONF="$T/c2.conf" ACTIVE="ai" sh "$BEEP" report; check "service up but the url fails: 1 + 1 + bad chime" "$(tones)" 5
printf 'wa=linked\nsync=fail\n' > "$T/status.env"
printf 'BEEP_STATUS_FILE="%s"\nBEEP_CHECKS="status:wa=linked optional:sync=ok optional:other=ok"\n' "$T/status.env" > "$T/c3.conf"
reset; BALTA_BEEP_CONF="$T/c3.conf" sh "$BEEP" report; check "status ok, optional bad, optional unset is skipped: 1+2+bad chime" "$(tones)" 6
printf 'wa=lost\n' > "$T/status.env"
reset; BALTA_BEEP_CONF="$T/c3.conf" sh "$BEEP" report; check "a status that is not the expected value is bad" "$(lastnote)" "[10;349]"

# ---- the old names still work (the Balta Hive passes HIVE_* settings)
printf 'HIVE_STATUS_FILE=%s\n' "$T/status.env" > "$T/old.conf"; printf 'BEEP_CHECKS="status:wa=lost"\n' >> "$T/old.conf"
reset; BALTA_BEEP_CONF="$T/old.conf" sh "$BEEP" report; check "HIVE_STATUS_FILE in the config is still read (status ok: 1 + 1 + good chime)" "$(tones)" 4
reset; env -u BALTA_BEEP_TTY -u BALTA_BEEP_NOROOT -u BALTA_BEEP_SLEEP -u BALTA_BEEP_STATE -u BALTA_BEEP_MUTE HIVE_BEEP_NOROOT=1 HIVE_BEEP_SLEEP=true HIVE_BEEP_TTY="$T/tty" HIVE_BEEP_STATE="$T/state" sh "$BEEP" tick; check "HIVE_BEEP_* variables are still read" "$(tones)" 1

# ---- health: a warning only once per problem
reset; sh "$BEEP" health; check "health with nothing wrong is silent" "$(tones)" 0
exit $fail
