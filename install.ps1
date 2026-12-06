# Installs NOVA (sign-in briefing) and NOVA Dev (project briefing watcher)
# to %LOCALAPPDATA%\Nova and makes both start at every sign-in.
# Run with -Uninstall to remove everything again.
param([switch]$Uninstall)

$dest    = Join-Path $env:LOCALAPPDATA "Nova"
$startup = [Environment]::GetFolderPath("Startup")
$links   = @{ "Nova.lnk" = "launch.vbs"; "Nova Dev.lnk" = "launch-dev-watcher.vbs" }

# clean up the older "Jarvis" version if it's there
Remove-Item (Join-Path $startup "Jarvis.lnk") -ErrorAction SilentlyContinue
Remove-Item (Join-Path $env:LOCALAPPDATA "Jarvis") -Recurse -Force -ErrorAction SilentlyContinue

# stop a running watcher so its files can be replaced
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like "*nova-dev-watcher.ps1*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

if ($Uninstall) {
    $links.Keys | ForEach-Object { Remove-Item (Join-Path $startup $_) -ErrorAction SilentlyContinue }
    Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue
    "NOVA removed."
    return
}

New-Item -ItemType Directory $dest -Force | Out-Null
foreach ($f in "nova.ps1", "nova-dev.ps1", "nova-dev-watcher.ps1", "settings.example.ps1") { Copy-Item (Join-Path $PSScriptRoot $f) $dest -Force }
$mySettings = Join-Path $PSScriptRoot "settings.ps1"
if (Test-Path $mySettings) { Copy-Item $mySettings $dest -Force }   # your personal settings, if you made them
if ($PSCommandPath -ne (Join-Path $dest "install.ps1")) { Copy-Item $PSCommandPath (Join-Path $dest "install.ps1") -Force }

# Tiny VBScript launchers so no console window flashes
function New-Launcher($vbs, $script) {
@"
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$dest\$script""", 0, False
"@ | Set-Content (Join-Path $dest $vbs) -Encoding ASCII
}
New-Launcher "launch.vbs" "nova.ps1"
New-Launcher "launch-dev-watcher.vbs" "nova-dev-watcher.ps1"
New-Launcher "launch-dev.vbs" "nova-dev.ps1"    # run NOVA Dev by hand any time

$sh = New-Object -ComObject WScript.Shell
foreach ($l in $links.GetEnumerator()) {
    $s = $sh.CreateShortcut((Join-Path $startup $l.Key))
    $s.TargetPath = "$env:WINDIR\System32\wscript.exe"
    $s.Arguments  = "`"$dest\$($l.Value)`""
    $s.Save()
}
# Start-menu shortcut to summon NOVA Dev manually
$s = $sh.CreateShortcut((Join-Path ([Environment]::GetFolderPath("Programs")) "NOVA Dev.lnk"))
$s.TargetPath = "$env:WINDIR\System32\wscript.exe"; $s.Arguments = "`"$dest\launch-dev.vbs`""; $s.Description = "NOVA Dev project briefing"
$s.Save()

# start the watcher now so it works without signing out
Start-Process "$env:WINDIR\System32\wscript.exe" "`"$dest\launch-dev-watcher.vbs`""

"Installed to $dest"
