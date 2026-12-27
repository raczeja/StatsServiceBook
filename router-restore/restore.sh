#!/bin/sh
# Odtwarza ustawienia routera z kopii na dysku USB.
#   sh restore.sh                 tylko pokazuje, co by zrobil
#   sh restore.sh --apply         odtwarza
#   sh restore.sh --archive FILE    uzywa wskazanej kopii zamiast ostatniej dobrej
#   sh restore.sh --root DIR  test: pliki trafiaja do DIR, bez pakietow i uslug
# Siec, Wi-Fi, zapora, haslo i certyfikaty: zawsze pokazuje roznice i pyta.
# Bez odpowiedzi (np. bez terminala) zostawia to, co jest na routerze.
set -u
. "$(dirname "$0")/lib.sh"

APPLY=0; ROOT=""; ARC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --archive) ARC="${2:-}"; shift ;;
    --root)  ROOT="${2:-}"; [ -d "$ROOT" ] && [ "$ROOT" != / ] || { echo "BŁĄD: --root wymaga istniejącego katalogu testowego" >&2; exit 1; }; shift ;;
    *) sed -n '2,8p' "$0"; exit 1 ;;
  esac
  shift
done

# Pliki przywracane bez pytania, gdy wersja OpenWrt jest ta sama.
SAFE="etc/config/fstab etc/config/samba4 etc/samba/smb.conf.template etc/config/minidlna etc/config/nlbwmon
etc/config/hd-idle etc/config/adblock-fast etc/config/vnstat etc/config/luci_statistics
etc/config/attendedsysupgrade etc/msmtprc etc/syslog-ng.conf etc/logrotate.conf
etc/strava-leaderboard.conf etc/strava-my-activities.conf etc/healthsync-activities.conf
etc/strava-restore.conf etc/strava-restore.sh etc/rc.local etc/sysupgrade.conf"
# Pliki, o ktore skrypt zawsze pyta.
ASK="etc/config/network etc/config/wireless etc/config/firewall etc/config/dhcp etc/config/system
etc/config/dropbear etc/config/uhttpd etc/uhttpd.crt etc/uhttpd.key etc/dropbear/dropbear_ed25519_host_key
etc/dropbear/dropbear_ecdsa_host_key etc/dropbear/dropbear_rsa_host_key"

umask 077
W="$(mktemp -d /tmp/rrr.XXXXXX)" || exit 1
trap 'rm -rf "$W"' EXIT
trap 'exit 1' INT TERM HUP
ERR=0; CH=0; SKIP=0; CHANGED=" "; SAVE=""
bad() { echo "  BŁĄD: $*"; ERR=$((ERR + 1)); }

ask() { # <pytanie>
  if [ -n "$ROOT" ] && [ -n "${RR_ANSWER:-}" ]; then _a="$RR_ANSWER"
  elif ( : < /dev/tty ) 2>/dev/null; then
    printf '  %s [tak/nie]: ' "$1" > /dev/tty; IFS= read -r _a < /dev/tty || _a=nie
  else _a=nie; fi
  case "$_a" in tak|TAK|t|T) return 0 ;; *) return 1 ;; esac
}

# --- 1. kopia ----------------------------------------------------------------
[ -n "$ARC" ] || ARC="$(latest_backup)"
[ -n "$ARC" ] && [ -s "$ARC" ] || { echo "BŁĄD: nie ma dobrej kopii w $BACKUPS. Wskaż ją przez --archive FILE." >&2; exit 1; }
mkdir "$W/k" "$W/b"
{ tar xzf "$ARC" -C "$W/k" && ( cd "$W/k" && md5sum -c md5.txt >/dev/null 2>&1 ) && tar xzf "$W/k/etc.tgz" -C "$W/b"; } ||
  { echo "BŁĄD: kopia $ARC jest uszkodzona. Nic nie zmieniono." >&2; exit 1; }
echo "Kopia:       $ARC"
[ -s "$W/k/problems.txt" ] && { echo "UWAGA: przy tworzeniu tej kopii były zastrzeżenia:"; sed 's/^/  /' "$W/k/problems.txt"; }

OLD_V="$(release_id "$W/k/openwrt_release")"; NEW_V="$(release_id "${RR_RELEASE:-/etc/openwrt_release}")"
echo "Wersja:      kopia $OLD_V, router $NEW_V"
SAMEV=1; [ "$OLD_V" = "$NEW_V" ] || { SAMEV=0; echo "UWAGA: inna wersja OpenWrt. Zapytam o każdy plik, który się różni."; }
if [ "$APPLY" = 1 ]; then echo "Tryb:        ODTWARZANIE"; else echo "Tryb:        PODGLĄD, nic nie zmieniam (zmiany dopiero z --apply)"; fi

# Dyski USB nie moga wrocic na liste sysupgrade.
if [ -f "$W/b/etc/sysupgrade.conf" ]; then
  grep -vE '^/(mnt|media)(/|$)' "$W/b/etc/sysupgrade.conf" > "$W/su"; cat "$W/su" > "$W/b/etc/sysupgrade.conf"
fi

put() { # <plik w kopii> <cel>; stary plik zachowany w $SAVE
  if [ -z "$SAVE" ]; then
    SAVE="${ROOT:-$RR}/before-restore-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$SAVE" || { bad "nie można utworzyć $SAVE"; return 1; }
  fi
  if [ -e "$2" ]; then
    _rel="${2#"$ROOT"/}"; mkdir -p "$SAVE/$(dirname "$_rel")"
    cp -p "$2" "$SAVE/$_rel" || { bad "nie można zachować starego $2, pomijam"; return 1; }
  fi
  mkdir -p "$(dirname "$2")"
  if cp -p "$1" "$2.rr-new" && mv "$2.rr-new" "$2"; then CH=$((CH + 1)); CHANGED="$CHANGED${2#"$ROOT"/} "; echo "  przywrócono /${2#"$ROOT"/}"
  else rm -f "$2.rr-new"; bad "nie udało się zapisać $2"; fi
}

restore_file() { # <sciezka> <safe|ask>
  s="$W/b/$1"; d="$ROOT/$1"
  [ -f "$s" ] || return 0
  [ -f "$d" ] && cmp -s "$s" "$d" && return 0
  mode="$2"
  if [ -f "$d" ]; then
    [ "$SAMEV" = 1 ] || mode=ask
    echo "  /$1 różni się (- na routerze, + w kopii):"
    case "$1" in *_host_key|*.crt|*.key) echo "      (plik z kluczem, treści nie pokazuję)" ;; *) show_diff "$d" "$s" ;; esac
  else
    echo "  /$1: brak na routerze, jest w kopii"
  fi
  if [ "$APPLY" = 0 ]; then
    CH=$((CH + 1)); if [ "$mode" = ask ]; then echo "    -> przy --apply zapytam"; else echo "    -> do przywrócenia"; fi
  elif [ "$mode" = safe ] || ask "Przywrócić /$1 z kopii?"; then put "$s" "$d"
  else echo "    -> zostawiam obecny"; SKIP=$((SKIP + 1)); fi
}
has_changed() { case "$CHANGED" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# --- 2. pakiety --------------------------------------------------------------
echo; echo "== Pakiety"
installed_pkgs > "$W/inst"
grep -vxF -f "$W/inst" "$W/k/packages.txt" > "$W/miss"
if [ ! -s "$W/miss" ]; then echo "  komplet"
else
  echo "  brakuje: $(tr '\n' ' ' < "$W/miss")"
  if [ -n "$ROOT" ]; then echo "  test: pomijam instalację"
  elif [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "    -> do zainstalowania"
  else
    if command -v apk >/dev/null 2>&1; then PM_UP="apk update"; PM_ADD="apk add"; else PM_UP="opkg update"; PM_ADD="opkg install"; fi
    if $PM_UP > "$W/pm.log" 2>&1; then
      # Najpierw wszystkie razem; gdy to sie nie uda, po kolei, zeby jeden zly nie zablokowal reszty.
      # shellcheck disable=SC2046
      if ! $PM_ADD $(cat "$W/miss") >> "$W/pm.log" 2>&1; then
        while IFS= read -r p; do $PM_ADD "$p" >> "$W/pm.log" 2>&1 < /dev/null || bad "nie zainstalowano pakietu $p"; done < "$W/miss"
      fi
      CH=$((CH + 1)); echo "  instalacja zakończona"
    else bad "nie można pobrać listy pakietów. Czy router ma internet? Podłącz go i uruchom skrypt ponownie"; fi
  fi
fi

# --- 3. pliki ----------------------------------------------------------------
echo; echo "== Ustawienia"
B0=$CH
for f in $SAFE; do restore_file "$f" safe; done
# Nowe pakiety zostawiaja wlasne wersje ustawien z ta sama nazwa; powyzsze je zastapilo.

K="$W/b/etc/dropbear/authorized_keys"; KD="$ROOT/etc/dropbear/authorized_keys"
if [ -s "$K" ]; then
  if [ -f "$KD" ]; then grep -vxF -f "$KD" "$K" > "$W/keys"; else cp "$K" "$W/keys"; fi
  if [ -s "$W/keys" ]; then
    echo "  klucze SSH do dodania: $(grep -c . "$W/keys")"
    CH=$((CH + 1))
    if [ "$APPLY" = 1 ]; then
      mkdir -p "$ROOT/etc/dropbear"
      { [ -f "$KD" ] && cat "$KD"; echo; cat "$W/keys"; } | grep . > "$W/keys.all"
      cat "$W/keys.all" > "$KD" && chmod 600 "$KD" && echo "  dodano klucze SSH, obecne zostały" || bad "nie dodano kluczy SSH"
    fi
  fi
fi
[ "$CH" = "$B0" ] && [ "$SKIP" = 0 ] && echo "  bez różnic"

echo; echo "== Sieć, Wi-Fi, zapora i inne ustawienia, o które pytam"
B0=$CH; S0=$SKIP
for f in $ASK; do restore_file "$f" ask; done
R1="$(grep '^root:' "$W/b/etc/shadow" 2>/dev/null)"; R2="$(grep '^root:' "$ROOT/etc/shadow" 2>/dev/null)"
if [ -n "$R1" ] && [ -f "$ROOT/etc/shadow" ] && [ "$(echo "$R1" | cut -d: -f2)" != "$(echo "$R2" | cut -d: -f2)" ]; then
  echo "  hasło administratora (root) jest inne niż w kopii"
  if [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "    -> przy --apply zapytam"
  elif ask "Przywrócić hasło administratora z kopii?"; then
    { echo "$R1"; grep -v '^root:' "$ROOT/etc/shadow"; } > "$W/shadow" && put "$W/shadow" "$ROOT/etc/shadow"
  else echo "    -> zostawiam obecne"; SKIP=$((SKIP + 1)); fi
fi
[ "$CH" = "$B0" ] && [ "$SKIP" = "$S0" ] && echo "  bez różnic"

# --- 4. dyski, Strava, cron, uslugi -------------------------------------------
echo; echo "== Dyski, Strava, cron i usługi"
CRON_B="$W/b/etc/crontabs/root"; CRON_D="$ROOT/etc/crontabs/root"
if [ "$APPLY" = 1 ] && [ -z "$ROOT" ]; then
  if ! is_mounted /mnt/sda5 || ! is_mounted /mnt/adata; then
    /etc/init.d/fstab enable 2>/dev/null; block mount 2>/dev/null; sleep 3
  fi
  for p in /mnt/sda5 /mnt/adata; do if is_mounted "$p"; then echo "  $p zamontowany"; else bad "$p nadal niezamontowany"; fi; done
fi

BUNDLE="$( STRAVA_BUNDLE_DIR=""; [ -f "$W/b/etc/strava-restore.conf" ] && . "$W/b/etc/strava-restore.conf"; echo "$STRAVA_BUNDLE_DIR" )"
[ -f "$BUNDLE/install.sh" ] || BUNDLE="$DISK${BUNDLE#/mnt/sda5}"
NEED=0
if [ ! -f "$BUNDLE/install.sh" ]; then bad "brak paczki Stravy: $BUNDLE"
else
  for f in "$BUNDLE"/strava-my-html-*.sh "$BUNDLE/strava-lib.sh"; do cmp -s "$f" "/usr/bin/${f##*/}" || NEED=1; done
  for p in "strava-leaderboard.sh /usr/bin/strava-leaderboard" "strava-my-activities.sh /usr/bin/strava-my-activities"; do cmp -s "$BUNDLE/${p%% *}" "${p#* }" || NEED=1; done
  [ -x /www/cgi-bin/config-edit ] && [ -e /www/strava/me/index.html ] && [ -e /www/strava/index.html ] || NEED=1
  if [ "$NEED" = 0 ]; then echo "  skrypty Stravy aktualne"
  elif [ -n "$ROOT" ]; then echo "  test: pomijam install.sh"
  elif [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "  skrypty Stravy -> do zainstalowania (install.sh)"
  elif ! is_mounted /mnt/sda5; then bad "pomijam Stravę, bo /mnt/sda5 nie jest zamontowany"
  elif sh "$BUNDLE/install.sh" > "$RR/last-install.log" 2>&1; then CH=$((CH + 1)); echo "  zainstalowano skrypty Stravy"
  else bad "install.sh nie dokończył pracy, szczegóły: $RR/last-install.log"; fi
fi

# Cron na koncu, bo install.sh wpisuje swoje domyslne godziny.
if [ -s "$CRON_B" ] && ! cmp -s "$CRON_B" "$CRON_D"; then
  echo "  cron różni się (- na routerze, + w kopii):"; [ -f "$CRON_D" ] && show_diff "$CRON_D" "$CRON_B"
  if [ "$APPLY" = 0 ]; then CH=$((CH + 1)); echo "    -> do przywrócenia"
  else put "$CRON_B" "$CRON_D"; [ -n "$ROOT" ] || { chmod 600 "$CRON_D"; /etc/init.d/cron enable; /etc/init.d/cron restart; }; fi
else echo "  cron bez zmian"; fi

if [ "$APPLY" = 1 ] && [ -z "$ROOT" ]; then
  sh "$RR/setup.sh" >/dev/null || bad "nie udało się włączyć codziennej kopii"
  for s in samba4:smbd minidlna:minidlnad nlbwmon:nlbwmon; do
    n="${s%%:*}"
    [ -x "/etc/init.d/$n" ] || { bad "usługa $n nie jest zainstalowana"; continue; }
    /etc/init.d/"$n" enabled || /etc/init.d/"$n" enable
    if has_changed "etc/config/$n" || ! pidof "${s#*:}" >/dev/null 2>&1; then /etc/init.d/"$n" restart >/dev/null 2>&1; echo "  $n uruchomiony ponownie"; fi
  done
  for f in network wireless firewall dhcp system dropbear; do
    has_changed "etc/config/$f" && { echo "  UWAGA: zmiany w sieci lub systemie zadziałają po restarcie routera. Zrestartuj go, gdy będzie Ci wygodnie."; break; }
  done
fi

# --- 5. podsumowanie ----------------------------------------------------------
echo
if [ "$APPLY" = 0 ]; then
  [ "$ERR" = 0 ] || echo "Problemy: $ERR."
  if [ "$CH" = 0 ]; then echo "Nic do zrobienia: router zgadza się z kopią."
  else echo "Do zrobienia: $CH. Aby odtworzyć: sh $RR/restore.sh --apply"; fi
else
  echo "Zmiany: $CH, pominięte: $SKIP, błędy: $ERR."
  [ -z "$SAVE" ] || echo "Poprzednie pliki: $SAVE"
  if [ -z "$ROOT" ]; then echo; sleep 5; sh "$RR/check.sh" || ERR=$((ERR + 1)); fi
fi
[ "$ERR" = 0 ]
