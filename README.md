# balta-beep

A headless BALTA server (a mini PC with no screen) talks through its **PC speaker**: boot and shutdown melodies, a status report after boot, a sound when the network or a watched service goes down or comes back, a warning for a full disk, low memory or heat. Every sound is a short melody, and the shape tells the meaning:

**rising = good, falling = bad, fast alternating = urgent.**

It is the generalized successor of `hive-beep` (from the Balta Hive repo). The melodies are the same; what the boot report listens to is now a setting, so any server can use it.

## Install

```sh
sudo git clone https://github.com/BALTA-Robotics/balta-beep /opt/balta-beep
sudo bash /opt/balta-beep/install.sh --user balta --watch "nginx postgresql"
sudo balta-beep demo        # plays every sound once, with its name
balta-beep help             # the legend
```

`install.sh` is safe to run again. Options: `--user` (who may make a sound without a password, default the sudo user), `--watch "a b"` (systemd units that get svc-up / svc-down sounds and a tone in the boot report), `--checks "..."` (the report checks, below), `--status-file PATH`, `--ssh-login` (a tick on every SSH login, off by default), `--migrate-hive` (this PC ran the old `hive-beep`). A daily timer (`balta-beep-update.timer`) pulls this repository and reinstalls, keeping the settings.

## The boot report

About 45 seconds after boot: one tone per part, **high short beep = ok, long low note = not ok**, then a closing chime (rising = everything ok, falling = something is not). The first tone is always the network (the default gateway answers a ping); then one tone per check in `BEEP_CHECKS` in `/etc/balta-beep.conf`.

A check is one or more conditions joined with `+` (all must hold):

| condition | ok when |
|---|---|
| `service:NAME` | the systemd unit is active |
| `url:URL` | the address answers with a success status within 3 seconds |
| `status:KEY=VALUE` | `KEY=VALUE` is in the status file (`BEEP_STATUS_FILE`, a `key=value` file a program writes) |
| `optional:KEY=VALUE` | like `status:`, but the check is skipped when `KEY` is not set at all |

Example: `BEEP_CHECKS="service:ollama+url:http://127.0.0.1:11434/api/version service:balta status:whatsapp=linked optional:superapp=ok"`. With no checks the report is the network tone and the chime.

## Making a sound from your own program

`sudo balta-beep EVENT` (the install lets the chosen user do that without a password). Any program can play: `boot shutdown net-up net-down svc-up svc-down warn update-start update-ok update-fail ssh-login tick`, and the application sounds the Balta Hive uses (`wa-*`, `emergency-*`, `sync-*`). `balta-beep help` lists them all.

Quiet hours: `balta-beep mute` (only emergencies, a service down, warnings and a failed update still play), `balta-beep unmute`.

## Settings

`/etc/balta-beep.conf` (written by `install.sh`): `BEEP_USER`, `BEEP_WATCH`, `BEEP_CHECKS`, `BEEP_STATUS_FILE`. Environment overrides for testing: `BALTA_BEEP_TTY`, `BALTA_BEEP_STATE`, `BALTA_BEEP_SLEEP`, `BALTA_BEEP_COOLDOWN`, `BALTA_BEEP_FORCE`, `BALTA_BEEP_NOROOT`. The old `HIVE_BEEP_*` names and the `hive-beep` command name keep working.

## Tests

`sh test/beep.test.sh`: no root, console or systemd needed (the console is a file, `systemctl`/`curl`/`ip`/`ping` are fakes). CI runs it on every push.
