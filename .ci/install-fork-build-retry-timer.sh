#!/usr/bin/env bash
# Install (or refresh) the systemd user timer that runs fork-build-retry.sh. Safe to re-run; re-run after moving the clone.
# bash, on the EC2 that holds ~/.netrc. No linger: the user manager starts with the first login after a reboot
# (Orca reconnects on its own), so retries pause while no session exists. See cr1315/orca#2.
#   journalctl --user -u fork-build-retry       # what each tick did
#   systemctl --user list-timers fork-build-retry.timer
set -euo pipefail
script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fork-build-retry.sh"
dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
mkdir -p "$dir"

cat > "$dir/fork-build-retry.service" <<EOF
[Unit]
Description=Re-run cr1315/orca fork-build when no macOS runner was acquired

[Service]
Type=oneshot
ExecStart=/usr/bin/bash $script
EOF

cat > "$dir/fork-build-retry.timer" <<'EOF'
[Unit]
Description=Sweep cr1315/orca fork-build every 15 minutes

[Timer]
OnCalendar=*:0/15
AccuracySec=1min

[Install]
WantedBy=timers.target
EOF

systemctl --user daemon-reload
systemctl --user enable --now fork-build-retry.timer
systemctl --user list-timers fork-build-retry.timer --no-pager
