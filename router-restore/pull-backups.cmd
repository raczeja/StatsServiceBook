@echo off
rem Copies router-restore (scripts and settings backups) from the router to the computer.
rem Run it from J:\router-backup. Deletes nothing.
setlocal
set "SRC=\\192.168.1.1\sda5\router-restore"
set "DST=%~dp0router-restore"
if not exist "%SRC%\backups\" (
  echo ERROR: cannot see %SRC%. Check that the router is on and Samba shares sda5.
  goto failed
)
robocopy "%SRC%" "%DST%" /E /XF .tmp-* /FFT /R:2 /W:3 /NP /NDL /NJH
if errorlevel 8 (
  echo ERROR: copying failed.
  goto failed
)
copy /Y "%DST%\README*.md" "%~dp0" >nul
echo.
echo OK: the copy is in %DST%
if /i not "%~1"=="/quiet" pause
exit /b 0
:failed
if /i not "%~1"=="/quiet" pause
exit /b 1
