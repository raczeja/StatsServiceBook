#!/bin/sh
# Podlacza zabezpieczenie na routerze: polecenia pre-sysupgrade i router-check,
# codzienna kopia o 3:30, wpisy w sysupgrade.conf i zapis logow systemowych na
# dysku. Mozna uruchamiac wielokrotnie.
set -eu
. "$(dirname "$0")/lib.sh"
need_disk
[ "$DISK" = /mnt/sda5 ] || { echo "BŁĄD: uruchom z /mnt/sda5/router-restore" >&2; exit 1; }
mkdir -p "$BACKUPS"; chmod 700 "$RR" "$BACKUPS"

for pair in pre-sysupgrade:pre-sysupgrade.sh router-check:check.sh; do
  bin="/usr/bin/${pair%%:*}"; script="$RR/${pair#*:}"
  cat > "$bin" <<EOF
#!/bin/sh
[ -f $script ] || { echo "BŁĄD: brak $script. Czy dysk sda5 jest zamontowany?" >&2; exit 1; }
exec sh $script "\$@"
EOF
  chmod 0755 "$bin"
  grep -qxF "$bin" /etc/sysupgrade.conf || echo "$bin" >> /etc/sysupgrade.conf
done

cron_line() { # <fragment rozpoznajacy stary wpis> <cala linia>
  crontab -l 2>/dev/null | grep -qxF "$2" && return 0
  { crontab -l 2>/dev/null | grep -vF "$1" || true; echo "$2"; } > /tmp/rr-cron.$$
  crontab /tmp/rr-cron.$$; rm -f /tmp/rr-cron.$$
  /etc/init.d/cron restart
}
cron_line "$RR/backup.sh" "30 3 * * * sh $RR/backup.sh >> /tmp/router-backup.log 2>&1"
echo "OK: polecenia pre-sysupgrade i router-check, kopia codziennie o 3:30"

# --- Logi systemowe na dysku, zeby po awarii bylo z czego szukac przyczyny ----
LOGS="$DISK/logs"
CONF=/etc/syslog-ng.d/sda5.conf
ROT=/etc/logrotate.d/sda5-syslog
if ! command -v syslog-ng >/dev/null 2>&1; then echo "UWAGA: brak syslog-ng, logi nie trafią na dysk"; exit 0; fi
# Folder istnieje tylko na dysku. Bez zamontowanego dysku syslog-ng go nie utworzy
# (create-dirs(no)), wiec log nie zapelni pamieci routera.
mkdir -p "$LOGS"; chmod 755 "$LOGS"
mkdir -p /etc/syslog-ng.d /etc/logrotate.d
cat > "$CONF.new" <<EOF
# Kopia logu systemowego na dysku USB (router-restore/setup.sh).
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
    echo "BŁĄD: syslog-ng odrzucił konfigurację, cofnięto zmianę:" >&2; tail -n 5 /tmp/rr-syslog.err >&2; exit 1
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
# Stan logrotate tez na dysku: domyslny plik ginie przy kazdym restarcie.
cron_line "$ROT" "40 3 * * * [ -d $LOGS ] && logrotate -s $LOGS/logrotate.status $ROT"
echo "OK: logi systemowe w $LOGS/syslog.log, 12 ostatnich archiwów"
