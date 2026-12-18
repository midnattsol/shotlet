param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw 'Expected a release version' }
$compiler = "${env:ProgramFiles(x86)}\NSIS\makensis.exe"
if (!(Test-Path $compiler)) {
    choco install nsis -y --no-progress
    if ($LASTEXITCODE) { throw 'NSIS installation failed' }
}
$binary = (Resolve-Path 'zig-out\release\x86_64-windows\bin\shotlet.exe').Path
New-Item -ItemType Directory -Force dist | Out-Null
& $compiler "/DVERSION=$Version" tools\release\windows.nsi
if ($LASTEXITCODE) { throw 'NSIS build failed' }

# Exercise the installer only on an empty, disposable runner.
$dir = "$env:LOCALAPPDATA\Programs\Shotlet"
$link = Join-Path ([Environment]::GetFolderPath('Programs')) 'Shotlet.lnk'
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Shotlet'
if ((Test-Path $dir) -or (Test-Path $link) -or (Test-Path $key)) {
    throw 'Existing installation detected'
}
$setup = "dist\Shotlet-v$Version-windows-x86_64-Setup.exe"
$proc = Start-Process $setup -ArgumentList '/S' -Wait -PassThru
if ($proc.ExitCode -ne 0) { throw 'Installation failed' }
$exe = Join-Path $dir 'shotlet.exe'
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
if ($shortcut.TargetPath -ne $exe -or $shortcut.Arguments -ne 'daemon') {
    throw 'Incorrect Start menu shortcut'
}
if ((Get-ItemProperty $key).DisplayVersion -ne $Version) { throw 'Incorrect version' }
if ((Get-FileHash $exe).Hash -ne (Get-FileHash $binary).Hash) {
    throw 'Installed binary differs from build'
}
python -I tools/check-capture.py $exe
if ($LASTEXITCODE) { throw 'Installed app tests failed' }
$proc = Start-Process "$dir\Uninstall.exe" -ArgumentList '/S' -Wait -PassThru
if ($proc.ExitCode -ne 0 -or (Test-Path $exe) -or (Test-Path $link) -or (Test-Path $key)) {
    throw 'Uninstall failed'
}
