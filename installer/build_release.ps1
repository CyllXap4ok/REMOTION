# Rebuilds REMOTION-Server.exe (PyInstaller) and the Inno Setup installer.
# Requirements: Python 3.10+ with server\requirements.txt + pyinstaller + pystray,
#               Inno Setup 6 (ISCC.exe).
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$server = Join-Path $root "server"
$py = "C:\Users\ppp20\AppData\Local\Programs\Python\Python314\python.exe"
if (-not (Test-Path $py)) { $py = "python" }

Push-Location $server
& $py -m pip install --quiet -r requirements.txt pyinstaller pystray
& $py -c "import sys; sys.path.insert(0, '.'); from remotion.tray import save_icon_file; save_icon_file(r'assets\remotion.ico')"
$helperProject = Join-Path $server "helpers\SensorHelper\SensorHelper.csproj"
if (Test-Path $helperProject) {
    $sensorsOut = Join-Path $server "remotion\sensors"
    & dotnet publish $helperProject -c Release -o $sensorsOut | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Не удалось собрать SensorHelper" }
}
$pawnio = Join-Path $server "assets\PawnIO_setup.exe"
if (-not (Test-Path $pawnio)) {
    New-Item -ItemType Directory -Force (Split-Path $pawnio) | Out-Null
    Invoke-WebRequest -Uri "https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe" -OutFile $pawnio
}
& $py -m PyInstaller --noconfirm --clean --onefile --windowed --uac-admin --name REMOTION-Server `
    --icon assets\remotion.ico `
    --add-data "remotion\sensors;remotion\sensors" `
    --collect-all comtypes --collect-all pycaw --collect-all screen_brightness_control `
    --collect-all wmi --collect-all pystray --collect-all qrcode --hidden-import win32timezone `
    remotion_server.py
Pop-Location

$iscc = @(
    "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
    "C:\Program Files\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw "Inno Setup 6 (ISCC.exe) не найден" }
& $iscc (Join-Path $PSScriptRoot "remotion.iss")
Write-Host "Готово: $root\dist\REMOTION-Server-Setup-1.0.0.exe"