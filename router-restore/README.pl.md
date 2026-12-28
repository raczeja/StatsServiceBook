# Router: kopia i odtwarzanie ustawień

Wszystko leży na dysku USB w `/mnt/sda5/router-restore`, więc przetrwa nieudaną aktualizację. Drugi egzemplarz jest na komputerze w `J:\router-backup`.

Polecenia wpisuj w PowerShell na komputerze.

## Przed aktualizacją

1. Zrób kopię i sprawdź router:

   ```
   ssh root@192.168.1.1 pre-sysupgrade
   ```

   Ostatnia linia musi być `OK`. Przy `STOP` nie aktualizuj, powód jest wypisany wyżej.

2. Uruchom na komputerze `J:\router-backup\pull-backups.cmd`.
3. Zaktualizuj przez LuCI (Attended Sysupgrade). Zostaw zaznaczone **zachowanie ustawień** i nie odłączaj zasilania.

## Po aktualizacji

Poczekaj około 5 minut i sprawdź:

```
ssh root@192.168.1.1 router-check
```

`RESULT: OK` oznacza koniec pracy. Gdy są linie `ERROR`, przejdź niżej.

## Gdy coś się nie udało

Podgląd, który niczego nie zmienia:

```
ssh -t root@192.168.1.1 sh /mnt/sda5/router-restore/restore.sh
```

Odtworzenie:

```
ssh -t root@192.168.1.1 sh /mnt/sda5/router-restore/restore.sh --apply
```

Skrypt przywraca pakiety, dyski, Sambę, MiniDLNA, nlbwmon, cron i Stravę. O sieć, Wi-Fi, zaporę i hasło pyta osobno. Odpowiedz `yes`, żeby je przywrócić. Potem zrestartuj router. Można go uruchamiać wiele razy. Poprzednie pliki zostają w `router-restore/before-restore-...`.

### Router stracił wszystkie ustawienia

1. Połącz komputer kablem. Adres routera to `192.168.1.1`, hasło jest puste.
2. Jeśli SSH ostrzega o zmienionym kluczu routera, to po utracie ustawień jest to normalne. Usuń stary wpis: `ssh-keygen -R 192.168.1.1`.
3. Ustaw hasło i połączenie z internetem w LuCI (http://192.168.1.1).
4. Uruchom odtwarzanie, jak wyżej.

### Nie ma folderu `/mnt/sda5`

Zaloguj się (`ssh root@192.168.1.1`) i zamontuj dysk po UUID:

```
block info
mkdir -p /mnt/sda5
mount -t ext4 "$(block info | grep 481d50d2-70d7-ce9a-8f50-1cbf3177c3b7 | cut -d: -f1)" /mnt/sda5
sh /mnt/sda5/router-restore/restore.sh
```

Jeśli polecenia `block` nie ma albo nie widać dysku, w systemie brakuje obsługi USB. Podłącz internet i zainstaluj ją, a potem powtórz montowanie:

```
apk update
apk add block-mount kmod-usb3 kmod-usb-storage kmod-usb-storage-uas kmod-fs-ext4 kmod-fs-exfat
```

W starszych wersjach OpenWrt zamiast `apk update` i `apk add` użyj `opkg update` i `opkg install`.

### Dysk USB nie działa

Użyj kopii z komputera. Skrypt odtworzy ustawienia, ale nie dane Stravy, bo one są tylko na dysku.

```
scp -r J:\router-backup\router-restore root@192.168.1.1:/tmp/
ssh -t root@192.168.1.1 sh /tmp/router-restore/restore.sh
```

## Dobrze wiedzieć

- Kopia powstaje codziennie o 3:30. Ręcznie: `ssh root@192.168.1.1 sh /mnt/sda5/router-restore/backup.sh`. Wynik nocnej kopii: `/tmp/router-backup.log`.
- Kopia, w której czegoś brakuje, dostaje nazwę `SUSPECT-...` i nie jest używana domyślnie. Jeśli zmiana była celowa, uruchom `backup.sh --accept`.
- Inną kopię wybierzesz przez `restore.sh --archive /mnt/sda5/router-restore/backups/NAME.tgz`.
- Log systemowy jest w `/mnt/sda5/logs/syslog.log`. Co miesiąc jest pakowany, zostaje 12 ostatnich archiwów.
- Stare kopie nie są kasowane. Jedna zajmuje ok. 0,6 MB.
- W kopiach są hasła, klucze i ciasteczko Stravy. Udział `sda5` nie ma hasła, więc odczyta je każdy w sieci domowej. Nie wysyłaj ich nikomu i nie dodawaj do gita.
- Nie dopisuj ścieżek `/mnt/...` do `/etc/sysupgrade.conf`. Dane z dysku nie zmieszczą się w pamięci routera i to najpewniej popsuło aktualizację 27.12.2026.
