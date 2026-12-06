# ==========================================================================
#  NOVA Dev watcher - runs quietly from sign-in.
#  Opens NOVA Dev when you start Antigravity or open C:\Projects in Explorer,
#  and pre-thinks the AI suggestions in the background when you close Antigravity.
# ==========================================================================
$ProjectsRoot    = "C:\Projects"
$IdeProcess      = "Antigravity IDE"     # process name of the IDE
$CooldownMinutes = 120                   # don't pop up again within this time
$CheckSeconds    = 3
$settingsFile = Join-Path $PSScriptRoot "settings.ps1"
if (Test-Path $settingsFile) { . $settingsFile }

# only one watcher at a time
$mutex = New-Object System.Threading.Mutex($false, "Local\NovaDevWatcher")
if (-not $mutex.WaitOne(0)) { exit }

$here      = Split-Path -Parent $MyInvocation.MyCommand.Path
$devScript = Join-Path $here "nova-dev.ps1"
$stateFile = Join-Path $here "dev-lastrun.txt"
$LogFile   = Join-Path $env:TEMP "nova-dev.log"
function Write-Log($msg) { "$(Get-Date -Format s)  [watcher] $msg" | Out-File $LogFile -Append -Encoding utf8 }

function Get-FolderWindows {
    # count of Explorer windows showing C:\Projects (or a folder inside it)
    $n = 0
    try {
        foreach ($w in (New-Object -ComObject Shell.Application).Windows()) {
            try { $p = $w.Document.Folder.Self.Path } catch { continue }
            if ($p -and ($p -eq $ProjectsRoot -or $p.StartsWith("$ProjectsRoot\", [StringComparison]::OrdinalIgnoreCase))) { $n++ }
        }
    } catch {}
    $n
}
function Start-Dev([string[]]$extra, [switch]$Low) {
    $a = @("-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", "`"$devScript`"") + $extra
    $proc = Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru
    if ($Low) { try { $proc.PriorityClass = "BelowNormal" } catch {} }
    $proc
}

Write-Log "started"
$wasIde = [bool](Get-Process -Name $IdeProcess -ErrorAction SilentlyContinue)
$wasFolder = Get-FolderWindows
$devProc = $null; $preProc = $null

while ($true) {
    Start-Sleep -Seconds $CheckSeconds
    $ide    = [bool](Get-Process -Name $IdeProcess -ErrorAction SilentlyContinue)
    $folder = Get-FolderWindows

    $opened = ($ide -and -not $wasIde) -or ($folder -gt $wasFolder)
    $devRunning = $devProc -and -not $devProc.HasExited
    if ($opened -and -not $devRunning) {
        $last = if (Test-Path $stateFile) { [datetime](Get-Content $stateFile) } else { [datetime]::MinValue }
        if (((Get-Date) - $last).TotalMinutes -ge $CooldownMinutes) {
            Write-Log "trigger ($(if($ide -and -not $wasIde){'Antigravity opened'}else{'Projects folder opened'}))"
            (Get-Date -Format s) | Set-Content $stateFile
            $devProc = Start-Dev
        }
    }
    # Antigravity just closed: you've finished a session, so pre-think for next time
    if ($wasIde -and -not $ide -and -not ($preProc -and -not $preProc.HasExited)) {
        Write-Log "Antigravity closed - pre-thinking"
        $preProc = Start-Dev @("-Precompute") -Low
    }
    $wasIde = $ide; $wasFolder = $folder
}
