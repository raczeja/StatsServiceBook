#!/bin/sh
# Installs the protection on the router: the pre-sysupgrade and router-check
# commands, a daily backup at 3:30, sysupgrade.conf entries and system logs on
# the disk. Safe to run more than once.
set -eu
. "$(dirname "$0")/lib.sh"
need_disk
[ "$DISK" = /mnt/sda5 ] || { echo "ERROR: run it from /mnt/sda5/router-restore" >&2; exit 1; }
mkdir -p "$BACKUPS"; chmod 700 "$RR" "$BACKUPS"

for pair in pre-sysupgrade:pre-sysupgrade.sh router-check:check.sh; do
  bin="/usr/bin/${pair%%:*}"; script="$RR/${pair#*:}"
  cat > "$bin" <<EOF
#!/bin/sh
[ -f $script ] || { echo "ERROR: $script is missing. Is the sda5 disk mounted?" >&2; exit 1; }
exec sh $script "\$@"
EOF
  chmod 0755 "$bin"
  grep -qxF "$bin" /etc/sysupgrade.conf || echo "$bin" >> /etc/sysupgrade.conf
done

cron_line() { # <fragment that identifies the old entry> <whole line>
  crontab -l 2>/dev/null | grep -qxF "$2" && return 0
  { crontab -l 2>/dev/null | grep -vF "$1" || true; echo "$2"; } > /tmp/rr-cron.$$
  crontab /tmp/rr-cron.$$; rm -f /tmp/rr-cron.$$
  /etc/init.d/cron restart
}
cron_line "$RR/backup.sh" "30 3 * * * sh $RR/backup.sh >> /tmp/router-backup.log 2>&1"
echo "OK: pre-sysupgrade and router-check commands, daily backup at 3:30"

# --- System logs on the disk, so a failure can be investigated afterwards ------
LOGS="$DISK/logs"
CONF=/etc/syslog-ng.d/sda5.conf
ROT=/etc/logrotate.d/sda5-syslog
if ! command -v syslog-ng >/dev/null 2>&1; then echo "WARNING: syslog-ng is missing, logs will not be written to the disk"; exit 0; fi
# The folder exists only on the disk. Without the disk mounted syslog-ng will not
# create it (create-dirs(no)), so the log cannot fill the router's memory.
mkdir -p "$LOGS"; chmod 755 "$LOGS"
mkdir -p /etc/syslog-ng.d /etc/logrotate.d
cat > "$CONF.new" <<EOF
# Copy of the system log on the USB disk (router-restore/setup.sh).
destination d_sda5 {
	file("$LOGS/syslog.log"
		create-dirs(no) perm(0600)
		template("\${R_YEAR}-\${R_MONTH}-\${R_DAY} \${R_HOUR}:\${R_MIN}:\${R_SEC} \${HOST} \${MSGHDR}\${MSG}\n"));
};
log { source(src); source(net); source(kernel); destination(d_sda5); };
EOF
if ! cmp -s "$CONF.new" "$CONF"; then
  [ -f "$CONF" ] && cp "$CONF" "/tmp/sda5.conf.old"
  mv "$CONF.new" "$CONF"
  if syslog-ng --syntax-only >/tmp/rr-syslog.err 2>&1; then /etc/init.d/syslog-ng restart
  else
    rm -f "$CONF"; [ -f /tmp/sda5.conf.old ] && mv /tmp/sda5.conf.old "$CONF"
    echo "ERROR: syslog-ng rejected the configuration, the change was undone:" >&2; tail -n 5 /tmp/rr-syslog.err >&2; exit 1
  fi
  rm -f /tmp/sda5.conf.old
fi
rm -f "$CONF.new"
cat > "$ROT" <<EOF
$LOGS/syslog.log {
	monthly
	maxsize 20M
	rotate 12
	compress
	missingok
	notifempty
	create 0600 root root
	postrotate
		/usr/sbin/syslog-ng-ctl reopen >/dev/null
	endscript
}
EOF
chmod 644 "$CONF" "$ROT"
# Keep the logrotate state on the disk too: the default file is lost on reboot.
cron_line "$ROT" "40 3 * * * [ -d $LOGS ] && logrotate -s $LOGS/logrotate.status $ROT"
echo "OK: system logs in $LOGS/syslog.log, last 12 archives kept"
