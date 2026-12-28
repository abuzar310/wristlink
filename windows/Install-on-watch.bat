@echo off
setlocal EnableExtensions DisableDelayedExpansion
title WristLink: install on the watch
rem Installs the WristLink watch app from Windows. Double-click it and follow the steps.
rem It gets Google's own "platform-tools" (adb) and the watch app, pairs with the watch over Wi-Fi,
rem and installs. Everything it downloads goes in %LOCALAPPDATA%\WristLink.

set "HOME_DIR=%LOCALAPPDATA%\WristLink"
set "APK=%HOME_DIR%\WristLink-watch.apk"
if not defined WRISTLINK_ADB set "WRISTLINK_ADB=%HOME_DIR%\platform-tools\adb.exe"
set "ADB=%WRISTLINK_ADB%"
set "APK_URL=https://github.com/abuzar310/wristlink/releases/download/latest/WristLink-watch.apk"
set "ADB_URL=https://dl.google.com/android/repository/platform-tools-latest-windows.zip"
if not exist "%HOME_DIR%" mkdir "%HOME_DIR%"

echo.
echo  WristLink: install on the watch
echo  ===============================
echo.
if exist "%ADB%" goto have_adb
echo  This needs Google's Android platform-tools, a free download of about 8 MB.
echo  Its terms are at https://developer.android.com/tools/releases/platform-tools
echo.
choice /c YN /n /m "  Do you agree to Google's terms, and want to download it? [Y/N] "
if errorlevel 2 goto stopped
echo  Downloading...
curl.exe -fsSL -o "%HOME_DIR%\tools.zip" "%ADB_URL%" || goto no_internet
tar.exe -xf "%HOME_DIR%\tools.zip" -C "%HOME_DIR%" || goto no_internet
del "%HOME_DIR%\tools.zip"
:have_adb

echo  Getting the newest watch app...
curl.exe -fsSL -o "%APK%" "%APK_URL%" || goto no_internet

rem Already paired with this computer earlier?
call "%ADB%" start-server >nul 2>&1
call :find_watch 6
if defined WATCH goto install

echo.
echo  On the watch, on the same Wi-Fi as this computer:
echo.
echo    1. Settings ^> About watch ^> Software information.
echo       Tap "Software version" until it says developer mode is on.
echo    2. Settings ^> Developer options. Turn on "ADB debugging", then open
echo       "Wireless debugging" and turn it on.
echo    3. There, tap "Pair new device". It shows a code and an address.
echo.

:ask_pair
set "PAIR_AT="
set "CODE="
set /p "PAIR_AT=  Address on the watch, like 192.168.1.20:41234  : "
if not defined PAIR_AT goto ask_again
set /p "CODE=  The 6-digit code                              : "
if not defined CODE goto ask_again
call "%ADB%" pair "%PAIR_AT%" "%CODE%" 2>&1 | findstr /i /c:"Successfully paired" >nul && goto paired
:ask_again
echo.
echo  That didn't pair. The code changes each time, so tap "Pair new device" again.
choice /c YN /n /m "  Try again? [Y/N] "
if errorlevel 2 goto stopped
goto ask_pair

:paired
echo  Paired. Connecting...
call :find_watch 10
if defined WATCH goto install
echo.
echo  Go back one screen on the watch, to "Wireless debugging". It shows another
echo  address there: the same first part, but a different number after the colon.
:ask_connect
set "CONNECT_AT="
set /p "CONNECT_AT=  Address on that screen                        : "
if not defined CONNECT_AT goto connect_again
call "%ADB%" connect "%CONNECT_AT%" >nul 2>&1
call :find_watch 5
if defined WATCH goto install
:connect_again
echo  That didn't connect.
choice /c YN /n /m "  Try again? [Y/N] "
if errorlevel 2 goto stopped
goto ask_connect

:install
echo  Installing on the watch. This can take a minute...
call "%ADB%" -s "%WATCH%" install -r "%APK%" >"%HOME_DIR%\install.log" 2>&1
findstr /b /c:"Success" "%HOME_DIR%\install.log" >nul && goto done
findstr /c:"INSTALL_FAILED_UPDATE_INCOMPATIBLE" "%HOME_DIR%\install.log" >nul || goto install_failed
echo.
echo  An older WristLink is on the watch and has to be removed first.
echo  You'll allow its permissions on the watch again afterwards.
choice /c YN /n /m "  Remove it and install the new one? [Y/N] "
if errorlevel 2 goto stopped
call "%ADB%" -s "%WATCH%" uninstall com.abuzar.wristlink >nul 2>&1
call "%ADB%" -s "%WATCH%" install "%APK%" >"%HOME_DIR%\install.log" 2>&1
findstr /b /c:"Success" "%HOME_DIR%\install.log" >nul && goto done

:install_failed
echo.
echo  The watch didn't take the app. It said:
type "%HOME_DIR%\install.log"
goto failed

:done
call "%ADB%" kill-server >nul 2>&1
echo.
echo  Done. WristLink is on the watch.
echo.
echo    1. On the watch: open WristLink, allow what it asks, tap Connect, then Start Pairing.
echo    2. On the iPhone: open WristLink and tap Connect watch.
echo    3. Turn "Wireless debugging" on the watch off again.
echo.
if not defined WRISTLINK_TEST pause
exit /b 0

rem Sets WATCH to the first connected device, waiting up to %1 seconds for one to show up.
:find_watch
set "WATCH="
for /l %%i in (1,1,%1) do (
  if not defined WATCH (
    for /f "skip=1 tokens=1,2" %%a in ('call "%ADB%" devices 2^>nul') do if "%%b"=="device" if not defined WATCH set "WATCH=%%a"
    if not defined WATCH ping -n 2 127.0.0.1 >nul
  )
)
exit /b 0

:no_internet
echo.
echo  The download didn't work. Check this computer's internet and run this file again.
goto failed

:stopped
echo.
echo  Stopped. Run this file again whenever you like.
:failed
echo.
if not defined WRISTLINK_TEST pause
exit /b 1
