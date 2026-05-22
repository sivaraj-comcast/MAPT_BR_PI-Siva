# MAPT_BR_PI Script Usage Guide

This document describes the main scripts in the BR Pi directory and how they are used to set up the MAP-T Border Relay (BR) Pi as described in the network topology.

## Main Setup Flow

1. **installer.sh**
   - Installs all required packages (Kea, RADVD, mosquitto, jq, etc.) and sets up the Python virtualenv.
   - Must be run as root/sudo.
   - Usage: `sudo bash installer.sh`

2. **jool_installer.sh**
   - Builds and installs the Jool MAP-T kernel module from source.
   - If installation reports errors or the module does not load, run `rebuild_jool.sh` to rebuild for the running kernel.
   - Usage: `bash jool_installer.sh`

3. **rebuild_jool.sh**
   - Rebuilds and reinstalls the Jool kernel module for the currently running kernel version. Use this when `jool_installer.sh` fails or after a kernel update.
   - Usage: `bash rebuild_jool.sh`

4. **apply_config.sh**
   - Orchestrates the full BR Pi setup. First waits for the LAN interface (`enx*` or `eth1`) to appear — if missing, performs a USB bus 2 reset and polls for up to 120 seconds. Then runs the following scripts in order:
     - `generate_mac_ipv6.sh`: Generates MAC to IPv6 mapping.
     - `generate_config.sh`: Loads config and device info, builds DHCPv6 reservations, and prepares the system for MAP-T operation.
     - `jool_apply.sh`: Applies Jool MAP-T configuration.
     - `generate_routes.sh`: Generates required routes for MAP-T operation.
     - `return_policy.sh`: Applies return routing policy.
   - Usage: `bash apply_config.sh [config_file]`

2. **at_boot_jool_start.sh**
   - Ensures Jool MAP-T is started at boot, with pre-checks for dependencies and config files.
   - Usage: Add to system boot scripts or run manually after boot.

3. **data.sh**
   - Contains system and policy configuration (paths, interfaces, addresses, mapping rules) used by other scripts.

4. **generate_config.sh**
   - Loads configuration and device info, builds DHCPv6 reservations, and prepares the system for MAP-T operation.
   - Usage: `bash generate_config.sh`

## Other Scripts
- Helpers for interface detection, service checks, and health monitoring (see script comments for details).

## Typical Setup Sequence
1. `bash installer.sh` — install all required packages (first time only; must run as root/sudo).
2. `bash jool_installer.sh` — build and install the Jool MAP-T kernel module.
   - If Jool reports errors after install, run `bash rebuild_jool.sh` to rebuild it for the currently running kernel.
3. Edit `data.sh` and `config_ui.json` as needed for your topology.
4. `bash apply_config.sh` — apply the full MAP-T configuration (generates MAC/IPv6 mappings, Kea config, Jool rules, routes, and return policy).
5. `bash scheduler_cron.sh` — install recurring cron jobs (at-boot apply, service checks, health monitoring).
6. Use health check scripts as needed to monitor and maintain the setup.

> **Important:** The `enx` (USB-to-Ethernet) LAN interface must be **physically connected to the CPE WAN port** before running the setup scripts so that the interface comes up and the DHCP server can assign addresses correctly.

## Configuration Note

In `config_ui.json`, the `mac` field for each device must be set to the WAN (erouter0) MAC address of the CPE device that is connected to the BR Pi LAN interface. This is required for correct DHCPv6 reservation and MAP-T mapping.

### Adding Multiple CEs

The setup supports multiple CEs connected via an Ethernet hub/switch to the BR Pi LAN adapter. To add a new CE:

1. Get the new CE's WAN MAC address (`ifconfig erouter0 | grep HWaddr` on the CE)
2. Choose a unique PSID (valid range 0–63 for `PSID_LEN=6`; check existing with `jq '.devices[].psid' config_ui.json`)
3. Add a new entry to the `devices` array in `config_ui.json`
4. Run `bash apply_config.sh` to regenerate all configs

See [MAPT_SIMULATION_SETUP.md](../MAPT_SIMULATION_SETUP.md) for the full step-by-step procedure.

## Cronjob Automation

The `scheduler_cron.sh` script manages recurring tasks using cron. It ensures the following jobs are present in the crontab:

- `@reboot (sleep 120; /bin/bash $SCRIPT_DIR/apply_config.sh) >> $SCRIPT_DIR/zboot_logs.log 2>&1`
   - Runs `apply_config.sh` at boot after a delay, logging output.
- `* * * * * /bin/bash $SCRIPT_DIR/clean_neitable.sh`
   - Cleans neighbor table every minute.
- `*/5 * * * * /bin/bash $SCRIPT_DIR/check_services.sh`
   - Checks service status every 5 minutes.
- `*/15 * * * * /bin/bash $SCRIPT_DIR/services_health_check.sh`
   - Runs health check every 15 minutes.
- `*/5 * * * * /bin/bash $SCRIPT_DIR/at_boot_check_eth0.sh`
   - Checks eth0 status every 5 minutes.
- `*/5 * * * * /bin/bash $SCRIPT_DIR/at_boot_check_lan_iface.sh`
   - Checks LAN interface status every 5 minutes.
- `0 4 */2 * * (echo '[CRON] BR_PI periodic reboot for fresh network session'; /sbin/reboot) >> $SCRIPT_DIR/zboot_logs.log 2>&1`
   - Reboots the BR Pi every other day at 4:00 AM, logging output.

To apply or update these cronjobs, run:

      bash scheduler_cron.sh

This will update the crontab for the current user and ensure all required jobs are present.

## Persistence Fixes

### apply_config.sh — LAN interface wait + Kea restart at boot

At the top of `apply_config.sh`, there is a LAN interface wait sequence that ensures the USB-to-Ethernet adapter is ready before running configuration scripts:

1. Checks for `enx*` or `eth1` interface
2. If missing, resets USB bus 2 via sysfs (deauthorize → 2s → reauthorize → 5s)
3. If still missing, polls every 5 seconds for up to 120 seconds
4. Logs the result and proceeds (with warning if interface never appeared)

The `start_kea_services.sh` call in `apply_config.sh` must be **uncommented** (enabled). This ensures Kea DHCPv6/DHCPv4 and radvd are restarted after the 120-second boot delay, by which time the USB LAN adapter is available. Without this, Kea fails to start at boot because the `enx70886b8a8abc` interface isn't present when systemd starts the service.

### at_boot_check_lan_iface.sh — USB adapter recovery

The RTL8153 USB-to-Ethernet adapter sometimes enumerates in CD-ROM mode (`0bda:8151`) after reboot instead of network mode (`0bda:8153`). The `at_boot_check_lan_iface.sh` script (runs every 5 minutes via cron) now includes USB bus reset recovery:

1. Detects if no `enx*` or `eth1` LAN interface is present
2. Deauthorizes USB bus 2 via sysfs (`echo 0 > /sys/bus/usb/devices/usb2/authorized`)
3. Waits 2 seconds, then reauthorizes (`echo 1 > ...`)
4. Waits 5 seconds for the adapter to re-enumerate as a network device
5. Falls back to `usbreset 0bda:8153` if sysfs path is unavailable

If the software reset doesn't work, the USB adapter may need to be physically unplugged and replugged.

## XB8 SSH Access (enable_ssh_xb8.sh)

The `enable_ssh_xb8.sh` script is a self-looping daemon deployed to the XB8's `/nvram/enable_ssh.sh`. It enables and maintains SSH access on port 2222, avoiding conflicts with the pmon-managed dropbear on port 22.

### What it does

1. Waits for the XB8 to finish booting (monitors `BootTime.log` for `boot_to_wan_uptime`)
2. Ensures a persistent dropbear RSA host key exists at `/nvram/dropbear_rsa_2222` (auto-generates if missing)
3. Adds `INPUT ACCEPT` firewall rules for port 2222 (IPv4 + IPv6)
4. Starts dropbear on port 2222 with blank-password authentication using the persistent key
5. Loops every 5 minutes, re-applying rules and restarting dropbear if needed

### Deployment

Copy the script to XB8 `/nvram/` via the SSH hop chain (see [SSH_ACCESS.md](../SSH_ACCESS.md) for details).

### After each XB8 reboot

Start the daemon via minicom serial console (use `setsid` so it survives the terminal closing):

```bash
setsid sh /nvram/enable_ssh.sh &
```

### SSH hop chain (from Mac)

```bash
ssh -t maptnatpi@10.26.52.73 \
  "sudo ssh -t root@192.168.12.101 \
    'ssh -o StrictHostKeyChecking=no -p 2222 root@fd12:3456:789a::150'"
```

### Design notes

- **Port 2222** avoids pmon, which auto-restarts port 22 dropbear with restrictive settings.
- **Persistent host key** at `/nvram/dropbear_rsa_2222` survives XB8 reboots (unlike `/tmp/.dropbear/` which is tmpfs and wiped on reboot). Auto-generated with `dropbearkey -t rsa` if missing.
- **`setsid` startup** ensures the daemon survives the minicom/serial terminal session closing.
- **`/nvram/`** is the only persistent writable partition on XB8 (rootfs is read-only squashfs/dm-verity), but has no auto-execution mechanism.
- The daemon prevents duplicate instances via a PID file at `/tmp/.enable_ssh.pid`.
- Logs are written to `/rdklogs/logs/enable_ssh.log`.
