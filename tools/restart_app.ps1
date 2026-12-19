param([string]$Serial = "R5CXB0K9F3D", [string]$Package = "com.remotion.remotion_app", [int]$WaitSeconds = 8)
$adb = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
& $adb -s $Serial shell am force-stop $Package | Out-Null
$dead = 0
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 400
    $p = & $adb -s $Serial shell pidof $Package 2>$null
    if ("$p".Trim().Length -eq 0) { $dead++; if ($dead -ge 2) { break } } else { $dead = 0 }
}
& $adb -s $Serial reverse tcp:47801 tcp:47801 | Out-Null
& $adb -s $Serial shell am start -n "$Package/.MainActivity" | Out-Null
Start-Sleep -Seconds $WaitSeconds