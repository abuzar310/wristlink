# Runs Install-on-watch.bat against a pretend adb, and once with the real downloads.
$ErrorActionPreference = "Stop"
$bat = "$PSScriptRoot\Install-on-watch.bat"
$dir = New-Item -ItemType Directory -Force "$env:TEMP\wl-test"
$env:WRISTLINK_TEST = "1"
$fake = "$dir\adb.bat"
$log = "$dir\calls.txt"

function Try-It($name, $answers, $expect, $code, $fakeBody) {
    Remove-Item "$dir\*" -Force -ErrorAction SilentlyContinue
    if ($fakeBody) {
        "@echo off`r`necho %* >>""$log""`r`n$fakeBody" -replace "(?<!`r)`n", "`r`n" | Set-Content -Encoding ascii $fake
        $env:WRISTLINK_ADB = $fake
    } else { Remove-Item Env:WRISTLINK_ADB -ErrorAction SilentlyContinue }
    $answers -join "`r`n" | Set-Content -Encoding ascii "$dir\in.txt"
    $out = cmd /c "`"$bat`" < `"$dir\in.txt`" 2>&1" | Out-String
    $ok = ($LASTEXITCODE -eq $code) -and ($out -match $expect)
    "$(if ($ok) {'ok   '} else {'FAIL '}) $name"
    if (-not $ok) { $out; if (Test-Path $log) { Get-Content $log }; exit 1 }
}

$connected = @"
if "%1"=="devices" (echo List of devices attached& echo 192.168.1.20:40000	device)
"@
Try-It "already connected: installs" @() "Done\. WristLink" 0 ($connected + "`nif ""%3""==""install"" echo Success")

$needsPair = @"
if "%1"=="devices" (echo List of devices attached& if exist "$dir\paired" echo adb-R5-x._adb-tls-connect._tcp	device)
if "%1"=="pair" if "%~3"=="123456" (echo Successfully paired to %2& echo x>"$dir\paired")
if "%3"=="install" echo Success
"@
Try-It "pairs, then installs" @("192.168.1.20:41234", "123456") "Done\. WristLink" 0 $needsPair

$needsConnect = @"
if "%1"=="devices" (echo List of devices attached& if exist "$dir\up" echo 192.168.1.20:40000	device)
if "%1"=="pair" echo Successfully paired to %2
if "%1"=="connect" echo x>"$dir\up"
if "%3"=="install" echo Success
"@
Try-It "asks for the second address when it must" @("192.168.1.20:41234", "123456", "192.168.1.20:40000") "Done\. WristLink" 0 $needsConnect

Try-It "a refused install shows why" @() "NOT_ENOUGH_SPACE" 1 ($connected + "`nif ""%3""==""install"" echo Failure [NOT_ENOUGH_SPACE]")

# The real downloads: gets as far as looking for a watch, then the answers run out
Remove-Item "$env:LOCALAPPDATA\WristLink" -Recurse -Force -ErrorAction SilentlyContinue
"y`r`n" | Set-Content -Encoding ascii "$dir\in.txt"
Remove-Item Env:WRISTLINK_ADB -ErrorAction SilentlyContinue
$job = Start-Process cmd -ArgumentList "/c `"`"$bat`" < `"$dir\in.txt`" > `"$dir\out.txt`" 2>&1`"" -PassThru -NoNewWindow
Start-Sleep 40
Stop-Process $job -Force -ErrorAction SilentlyContinue
$adb = "$env:LOCALAPPDATA\WristLink\platform-tools\adb.exe"
if (-not (Test-Path $adb)) { "FAIL  adb download"; Get-Content "$dir\out.txt" -TotalCount 40; exit 1 }
& $adb version
"apk: $((Get-Item "$env:LOCALAPPDATA\WristLink\WristLink-watch.apk").Length) bytes"
if ((Get-AuthenticodeSignature $adb).Status -ne "Valid") { "note: adb.exe has no valid Authenticode signature" }
"ok    real downloads"
