@echo off
rem Kopiuje router-restore (skrypty i kopie ustawien) z routera na komputer.
rem Uruchamiaj z J:\router-backup. Niczego nie kasuje.
setlocal
set "SRC=\\192.168.1.1\sda5\router-restore"
set "DST=%~dp0router-restore"
if not exist "%SRC%\backups\" (
  echo BLAD: nie widze %SRC%. Sprawdz, czy router dziala i czy Samba udostepnia sda5.
  goto failed
)
robocopy "%SRC%" "%DST%" /E /XF .tmp-* /FFT /R:2 /W:3 /NP /NDL /NJH
if errorlevel 8 (
  echo BLAD: kopiowanie sie nie udalo.
  goto failed
)
copy /Y "%DST%\README*.md" "%~dp0" >nul
echo.
echo OK: kopia jest w %DST%
if /i not "%~1"=="/quiet" pause
exit /b 0
:failed
if /i not "%~1"=="/quiet" pause
exit /b 1
