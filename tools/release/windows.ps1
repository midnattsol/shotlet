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

# Explicit opt-in, an upgrade, then restoration of the original setting.
# This changes a disposable runner's desktop preferences only.
if ($env:GITHUB_ACTIONS -eq 'true') {
    $startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Shotlet.lnk'
    $keyboard = 'HKCU:\Control Panel\Keyboard'
    $snip = 'PrintScreenKeyForSnippingEnabled'
    if (Test-Path $startup) { throw 'Unexpected startup shortcut' }
    foreach ($initial in @(1, $null)) {
        if ($null -eq $initial) {
            Remove-ItemProperty $keyboard -Name $snip -ErrorAction SilentlyContinue
        } else {
            New-ItemProperty $keyboard -Name $snip -PropertyType DWord -Value $initial -Force | Out-Null
        }
        foreach ($choice in @('/PRINTSCREEN=0', '/PRINTSCREEN=1', '/PRINTSCREEN=1')) {
            $proc = Start-Process $setup -ArgumentList "/S $choice" -Wait -PassThru
            if ($proc.ExitCode -ne 0) { throw 'Shortcut setup failed' }
            $current = (Get-ItemProperty $keyboard).$snip
            if ($choice -eq '/PRINTSCREEN=0') {
                if ((Test-Path $startup) -or $initial -ne $current) { throw 'Declining changed the shortcut' }
            } else {
                if ($null -eq $current -or $current -ne 0) { throw 'Snipping still enabled' }
                foreach ($path in @($startup, $link)) {
                    $item = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
                    if ($item.TargetPath -ne $exe -or $item.Arguments -ne 'daemon --print-screen') {
                        throw "Incorrect shortcut $path"
                    }
                }
            }
        }
        $proc = Start-Process "$dir\Uninstall.exe" -ArgumentList '/S' -Wait -PassThru
        if ($proc.ExitCode -ne 0 -or (Test-Path $startup) -or $initial -ne (Get-ItemProperty $keyboard).$snip) {
            throw 'Uninstall did not restore Print Screen'
        }
    }
}
