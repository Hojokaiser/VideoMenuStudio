# MKV menus for VLC on Windows: installs the plugin, then checks in VLC that it works.
# Start it with a double click on "Install on Windows.cmd".
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$test = Join-Path $here 'Menu test.mkv'

function Find-Vlc {
    foreach ($key in 'HKLM:\SOFTWARE\VideoLAN\VLC', 'HKLM:\SOFTWARE\WOW6432Node\VideoLAN\VLC') {
        $p = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if ($p -and $p.InstallDir -and (Test-Path (Join-Path $p.InstallDir 'vlc.exe'))) { return $p.InstallDir }
    }
    $d = Join-Path $env:ProgramFiles 'VideoLAN\VLC'
    if (Test-Path (Join-Path $d 'vlc.exe')) { return $d }
    return $null
}

# 0x8664 in the program's header means 64-bit
function Test-64Bit([string]$file) {
    $s = [IO.File]::Open($file, 'Open', 'Read', 'ReadWrite')
    try {
        $r = New-Object IO.BinaryReader($s)
        $s.Position = 0x3C; $s.Position = $r.ReadInt32() + 4
        return $r.ReadUInt16() -eq 0x8664
    } finally { $s.Close() }
}

try {
    $vlc = Find-Vlc
    if (-not $vlc) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw 'No VLC found. Install the 64-bit VLC from www.videolan.org, then start this again.' }
        if ((Read-Host 'No VLC found. Install VLC now? [y/N]') -notmatch '^[yY]') { throw 'VLC is needed first.' }
        & winget install --id VideoLAN.VLC --exact --architecture x64
        $vlc = Find-Vlc
        if (-not $vlc) { throw 'VLC could not be installed.' }
    }
    $exe = Join-Path $vlc 'vlc.exe'
    $v = (Get-Item $exe).VersionInfo
    Write-Host "Found VLC $($v.FileMajorPart).$($v.FileMinorPart).$($v.FileBuildPart) in $vlc"
    if ($v.FileMajorPart -ne 3 -or $v.FileMinorPart -ne 0) { throw 'This plugin is for VLC 3.0.' }
    if (-not (Test-64Bit $exe)) { throw 'This plugin is for the 64-bit VLC.' }
    while (Get-Process vlc -ErrorAction SilentlyContinue) { Read-Host 'VLC is open. Close it, then press Enter' | Out-Null }

    $setup = Get-ChildItem $here -Filter 'VLC-MKV-menus-*-Setup.exe' | Select-Object -First 1
    if (-not $setup) { throw 'The Setup file is missing from this folder.' }
    Write-Host 'Installing. Windows asks for permission, because VLC is in a protected folder.'
    # /D must come last and takes the folder without quotes
    $p = Start-Process $setup.FullName -ArgumentList "/S /D=$vlc" -Verb RunAs -Wait -PassThru
    if ($p.ExitCode -ne 0 -or -not (Test-Path (Join-Path $vlc 'plugins\demux\libmkvmenu_plugin.dll'))) { throw 'The plugin could not be installed.' }

    Write-Host 'Checking it in VLC, without a window...'
    $log = Join-Path $env:TEMP 'mkv-menus-check.txt'
    Remove-Item $log -ErrorAction SilentlyContinue
    $arg = "-I dummy --dummy-quiet --vout dummy --aout dummy --no-one-instance --run-time 2 --file-logging --log-verbose 2 --logfile `"$log`" `"$test`" vlc://quit"
    $p = Start-Process $exe -ArgumentList $arg -PassThru
    if (-not $p.WaitForExit(40000)) { $p.Kill(); throw "VLC did not finish the check. Its log is $log" }
    if ((Test-Path $log) -and (Select-String -Path $log -SimpleMatch 'using demux module "mkvmenu"' -Quiet)) {
        Write-Host 'OK: VLC uses the menu plugin.' -ForegroundColor Green
        Write-Host 'Now open "Menu test.mkv" in VLC: the button under the mouse should light up.'
    } else { throw "VLC did not use the plugin. Its log is $log" }
    $code = 0
} catch {
    Write-Host "PROBLEM: $($_.Exception.Message)" -ForegroundColor Red
    $code = 1
}
Read-Host 'Press Enter to close' | Out-Null
exit $code
