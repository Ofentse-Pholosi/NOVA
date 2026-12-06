# ==========================================================================
#  N.O.V.A. - sign-in briefing
#  Waits for the network, then greets you, reads the weather and reports on
#  how the PC is doing, with a natural neural voice and a 3D holographic orb.
# ==========================================================================

# ---------------- Default settings ----------------------------------------
# Don't edit these here: copy settings.example.ps1 to settings.ps1 and
# override what you like there (settings.ps1 is never committed to git).
$Title          = "sir"                # what NOVA calls you
$City           = ""                   # your area for the weather. Empty = detect from your connection
$MaxNetworkWait = 120                  # seconds to wait for Wi-Fi before giving up
$NeuralVoice    = "en-GB-SoniaNeural"  # try en-GB-RyanNeural, en-GB-LibbyNeural, en-GB-ThomasNeural
$VoiceRate      = "+0%"                # speed, e.g. "-5%" slower, "+8%" faster
$OfflineVoice   = "Hazel"              # Windows voice used when there's no internet
$settingsFile = Join-Path $PSScriptRoot "settings.ps1"
if (Test-Path $settingsFile) { . $settingsFile }
# --------------------------------------------------------------------------

$ErrorActionPreference = "Continue"
$LogFile = Join-Path $env:TEMP "nova.log"
function Write-Log($msg) { "$(Get-Date -Format s)  $msg" | Out-File $LogFile -Append -Encoding utf8 }
function Pick([string[]]$options) { $options | Get-Random }
$T  = if ($Title) { " $Title" } else { "" }    # " Boss" (no comma, so there's no pause before it)

# ---------- 1. Wait for the network ----------
function Test-Online {
    try {
        $r = Invoke-WebRequest "http://www.msftconnecttest.com/connecttest.txt" -UseBasicParsing -TimeoutSec 4
        return ($r.Content -like "Microsoft Connect Test*")
    } catch { return $false }
}
$online = $false
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt $MaxNetworkWait) {
    if ([Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable() -and (Test-Online)) { $online = $true; break }
    Start-Sleep -Seconds 3
}
Write-Log "Online=$online after $([int]$sw.Elapsed.TotalSeconds)s"

$ssid = $null
try {
    $line = (netsh wlan show interfaces) | Where-Object { $_ -match '^\s*SSID\s*:' } | Select-Object -First 1
    if ($line) { $ssid = ($line -split ':', 2)[1].Trim() }
} catch {}

# ---------- 2. Write the briefing, conversationally ----------
$s = New-Object System.Collections.Generic.List[string]
$now  = Get-Date
$part = if ($now.Hour -lt 12) { "morning" } elseif ($now.Hour -lt 18) { "afternoon" } else { "evening" }

$s.Add((Pick @("Good $part$T. Welcome back.",
               "Good $part$T. It's good to have you back.",
               "Ah, good $part$T. Nice to see you again.")))
$day = $now.Day
$suffix = if ($day -in 11,12,13) { "th" } else { switch ($day % 10) { 1 {"st"} 2 {"nd"} 3 {"rd"} default {"th"} } }
$s.Add("It's $($now.ToString('h:mm')) on $($now.ToString('dddd')), the $day$suffix of $($now.ToString('MMMM')).")

if (-not $online) {
    $s.Add("I can't seem to reach the internet just now, so I'll skip the weather.")
}

# Weather
if ($online) {
    try {
        $w   = Invoke-RestMethod "https://wttr.in/$([uri]::EscapeDataString($City))?format=j1" -TimeoutSec 10
        $cur = $w.current_condition[0]; $today = $w.weather[0]
        $place = if ($City) { $City } else { $w.nearest_area[0].areaName[0].value }
        $desc  = $cur.weatherDesc[0].value.Trim().ToLower()
        $s.Add((Pick @("Outside in $place, it's $($cur.temp_C) degrees with $desc.",
                       "Over in $place it's currently $($cur.temp_C) degrees, and $desc.")))
        $s.Add("We're looking at a high of $($today.maxtempC) today, cooling down to around $($today.mintempC) tonight.")
        $rain = ($today.hourly | ForEach-Object { [int]$_.chanceofrain } | Measure-Object -Maximum).Maximum
        if ($rain -ge 60)     { $s.Add("There's a good chance of rain later, so you might want to keep an umbrella handy.") }
        elseif ($rain -ge 30) { $s.Add("There's a slight chance of showers later on, nothing too serious.") }
    } catch {
        Write-Log "Weather failed: $_"
        $s.Add("The weather service isn't answering at the moment, I'm afraid.")
    }
}

# PC health
function Times($n) { switch ($n) { 1 {"once"} 2 {"twice"} default {"$n times"} } }
$issues = New-Object System.Collections.Generic.List[string]
try {
    $os   = Get-CimInstance Win32_OperatingSystem
    $cpu  = [int]((Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average)
    $ram  = [int](100 - ($os.FreePhysicalMemory / $os.TotalVisibleMemorySize * 100))
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    $diskFreePct = [int]($disk.FreeSpace / $disk.Size * 100)
    $diskFreeGB  = [int]($disk.FreeSpace / 1GB)

    if ($cpu -ge 80) {
        $top = (Get-Process | Sort-Object CPU -Descending | Select-Object -First 1).ProcessName
        $issues.Add("The processor is working quite hard, at $cpu percent. Most of that seems to be $top.")
    }
    if ($ram -ge 85) {
        $top = (Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 1).ProcessName
        $issues.Add("Memory is running high, at $ram percent, and $top is the biggest user.")
    }
    if ($diskFreePct -le 10) { $issues.Add("Your C drive is getting rather full. There's only about $diskFreeGB gigabytes left.") }

    $since = (Get-Date).AddDays(-1)
    $crash = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=41,6008; StartTime=$since} -ErrorAction SilentlyContinue)
    if ($crash.Count -gt 0) { $issues.Add("The PC shut down unexpectedly $(Times $crash.Count) in the past day. That's worth looking into.") }
    $bsod = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=1001; ProviderName='Microsoft-Windows-WER-SystemErrorReporting'; StartTime=$since} -ErrorAction SilentlyContinue)
    if ($bsod.Count -gt 0) { $issues.Add("I also found a blue screen crash in the logs.") }
    $crit = @(Get-WinEvent -FilterHashtable @{LogName='System'; Level=1; StartTime=$since} -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne 41 })
    if ($crit.Count -gt 0) { $issues.Add("And the system log has $($crit.Count) other critical $(if($crit.Count -gt 1){'events'}else{'event'}) from today.") }

    $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bat -and ($bat.BatteryStatus -notin 2,6,7,8,9) -and $bat.EstimatedChargeRemaining -le 25) {
        $issues.Add("Your battery's down to $($bat.EstimatedChargeRemaining) percent, so I'd plug in soon.")
    }

    if ($issues.Count -eq 0) {
        $cpuWords = if ($cpu -lt 30) { "the processor is barely breaking a sweat" } else { "the processor is at $cpu percent" }
        $s.Add((Pick @("Everything's running smoothly on my end.", "All systems are looking healthy.")))
        $s.Add("Right now $cpuWords, memory is at $ram percent, and you've got $diskFreeGB gigabytes of free space.")
    } else {
        $s.Add($(if ($issues.Count -eq 1) { "There's one thing worth your attention." } else { "Now, a couple of things worth your attention." }))
        $issues | ForEach-Object { $s.Add($_) }
    }
} catch {
    Write-Log "Health check failed: $_"
    $s.Add("I couldn't finish the system check this time.")
}

$s.Add((Pick @("That's everything for now. Have a great session$T.",
               "That's all from me. Let me know if you need anything.",
               "And that's your briefing. Enjoy your $part$T.")))
$s | ForEach-Object { Write-Log "SAY: $_" }

# ---------- 3. Voice ----------
# A "track" is one audio file plus its caption cues: @{ File; Cues = @(@{Start;End;Text}) }
$audioDir = Join-Path $env:TEMP "nova_audio"
Remove-Item $audioDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $audioDir | Out-Null
$tracks = @()

function Find-Python {
    foreach ($c in @("python", "py")) {
        $cmd = Get-Command $c -ErrorAction SilentlyContinue
        if ($cmd) {
            $exe = & $cmd.Source -c "import sys, edge_tts; print(sys.executable)" 2>$null
            if ($LASTEXITCODE -eq 0 -and $exe) { return $exe.Trim() }
        }
    }
    return $null
}

if ($online) {
    try {
        $py = Find-Python
        if (-not $py) { throw "edge-tts not found (pip install edge-tts)" }
        # Split into chunks of two sentences and generate them all at once (much faster than one long take)
        $jobs = @()
        for ($c = 0; $c * 2 -lt $s.Count; $c++) {
            $chunk = $s[($c * 2)..([math]::Min($c * 2 + 1, $s.Count - 1))] -join " "
            $base = Join-Path $audioDir ("chunk{0:D2}" -f $c)
            [IO.File]::WriteAllText("$base.txt", $chunk)
            $proc = Start-Process $py -ArgumentList @("-m", "edge_tts", "--voice", $NeuralVoice, "--rate=$VoiceRate",
                     "-f", "`"$base.txt`"", "--write-media", "`"$base.mp3`"", "--write-subtitles", "`"$base.srt`"") -WindowStyle Hidden -PassThru
            $jobs += @{ Proc = $proc; Base = $base }
        }
        $fmt = 'hh\:mm\:ss\,fff'
        foreach ($j in $jobs) {
            if (-not $j.Proc.WaitForExit(45000)) { $j.Proc.Kill(); throw "edge-tts timed out" }
            $mp3 = "$($j.Base).mp3"; $srt = "$($j.Base).srt"
            if (-not (Test-Path $mp3) -or (Get-Item $mp3).Length -lt 1000) { throw "edge-tts produced no audio" }
            $cues = @()
            foreach ($block in ((Get-Content $srt -Raw -Encoding UTF8) -split "(\r?\n){2,}")) {
                $ls = @($block -split "\r?\n" | Where-Object { $_.Trim() })
                if ($ls.Count -ge 3 -and $ls[1] -match '(\S+)\s*-->\s*(\S+)') {
                    $cues += @{ Start = [TimeSpan]::ParseExact($matches[1], $fmt, $null).TotalSeconds
                                End   = [TimeSpan]::ParseExact($matches[2], $fmt, $null).TotalSeconds
                                Text  = ($ls[2..($ls.Count - 1)] -join " ") }
                }
            }
            $tracks += @{ File = $mp3; Cues = $cues }
        }
        Write-Log "Neural voice OK: $NeuralVoice, $($tracks.Count) chunks"
    } catch { $tracks = @(); Write-Log "Neural voice failed, using offline voice: $_" }
}

if ($tracks.Count -eq 0) {
    Add-Type -AssemblyName System.Speech
    $ss = New-Object System.Speech.Synthesis.SpeechSynthesizer
    $v = $ss.GetInstalledVoices() | Where-Object { $_.VoiceInfo.Name -like "*$OfflineVoice*" } | Select-Object -First 1
    if ($v) { $ss.SelectVoice($v.VoiceInfo.Name) }
    $i = 0
    foreach ($l in $s) {
        $path = Join-Path $audioDir ("{0:D2}.wav" -f $i++)
        $ss.SetOutputToWaveFile($path); $ss.Speak($l); $ss.SetOutputToNull()
        $tracks += @{ File = $path; Cues = @(@{ Start = 0; End = 9999; Text = $l }) }
    }
    $ss.Dispose()
}

# ---------- 4. The holographic window ----------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="640" Height="300" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="False" Opacity="0">
  <Border x:Name="Card" CornerRadius="20" BorderThickness="1" Padding="18" Margin="20" RenderTransformOrigin="0.5,0.5">
    <Border.RenderTransform><ScaleTransform x:Name="CardScale" ScaleX="0.92" ScaleY="0.92"/></Border.RenderTransform>
    <Border.BorderBrush>
      <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
        <GradientStop Color="#9900E5FF" Offset="0"/><GradientStop Color="#2200E5FF" Offset="0.5"/><GradientStop Color="#99B388FF" Offset="1"/>
      </LinearGradientBrush>
    </Border.BorderBrush>
    <Border.Background>
      <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
        <GradientStop Color="#FC050B14" Offset="0"/><GradientStop Color="#FC0B1626" Offset="1"/>
      </LinearGradientBrush>
    </Border.Background>
    <Border.Effect><DropShadowEffect Color="#00E5FF" BlurRadius="28" ShadowDepth="0" Opacity="0.35"/></Border.Effect>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="210"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

      <Grid Width="210" Height="210" VerticalAlignment="Center" Margin="-10,-10,0,-10">
        <Ellipse x:Name="Glow" Margin="20">
          <Ellipse.Fill>
            <RadialGradientBrush>
              <GradientStop Color="#6600E5FF" Offset="0"/><GradientStop Color="#2200A0FF" Offset="0.5"/><GradientStop Color="#0000E5FF" Offset="1"/>
            </RadialGradientBrush>
          </Ellipse.Fill>
        </Ellipse>
        <Viewport3D x:Name="View" ClipToBounds="False">
          <Viewport3D.Camera>
            <PerspectiveCamera Position="0,0.4,6" LookDirection="0,-0.4,-6" UpDirection="0,1,0" FieldOfView="40"/>
          </Viewport3D.Camera>
          <ModelVisual3D>
            <ModelVisual3D.Content>
              <Model3DGroup>
                <AmbientLight Color="#404850"/>
                <DirectionalLight Color="#FFFFFF" Direction="-1,-1,-2"/>
                <PointLight Color="#00E5FF" Position="0,0,2.5"/>
              </Model3DGroup>
            </ModelVisual3D.Content>
          </ModelVisual3D>
          <ModelVisual3D x:Name="Scene"/>
        </Viewport3D>
      </Grid>

      <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="8,0,6,0">
        <TextBlock Text="N  O  V  A" FontFamily="Segoe UI Light" FontSize="28">
          <TextBlock.Foreground>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
              <GradientStop Color="#00E5FF" Offset="0"/><GradientStop Color="#B388FF" Offset="1"/>
            </LinearGradientBrush>
          </TextBlock.Foreground>
          <TextBlock.Effect><DropShadowEffect Color="#00E5FF" BlurRadius="12" ShadowDepth="0" Opacity="0.7"/></TextBlock.Effect>
        </TextBlock>
        <TextBlock x:Name="Status" Foreground="#5FA8B8" FontFamily="Consolas" FontSize="11" Margin="3,0,0,12"/>
        <TextBlock x:Name="Caption" Foreground="#EAFBFF" FontFamily="Segoe UI" FontSize="16"
                   TextWrapping="Wrap" Height="72" LineHeight="23"/>
        <StackPanel x:Name="Bars" Orientation="Horizontal" Height="30" Margin="0,10,0,0" HorizontalAlignment="Left"/>
      </StackPanel>
    </Grid>
  </Border>
</Window>
"@

$win     = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$caption = $win.FindName("Caption"); $status = $win.FindName("Status")
$glow    = $win.FindName("Glow");    $scene  = $win.FindName("Scene"); $barsPanel = $win.FindName("Bars")

$wa = [System.Windows.SystemParameters]::WorkArea
$win.Left = $wa.Right - $win.Width - 4
$win.Top  = $wa.Top + 4

# --- 3D geometry ---
Add-Type -AssemblyName PresentationCore
$M3 = "System.Windows.Media.Media3D"
function New-Torus([double]$Big, [double]$Small, [double]$arc = 1.0, [int]$segU = 72, [int]$segV = 12) {
    $mesh = New-Object "$M3.MeshGeometry3D"
    $pts = New-Object "$M3.Point3DCollection"; $nrm = New-Object "$M3.Vector3DCollection"; $idx = New-Object System.Windows.Media.Int32Collection
    for ($i = 0; $i -le $segU; $i++) {
        $u = 2 * [math]::PI * $arc * $i / $segU
        for ($j = 0; $j -le $segV; $j++) {
            $v = 2 * [math]::PI * $j / $segV
            $cv = [math]::Cos($v); $sv = [math]::Sin($v); $cu = [math]::Cos($u); $su = [math]::Sin($u)
            $pts.Add([System.Windows.Media.Media3D.Point3D]::new(($Big + $Small * $cv) * $cu, $Small * $sv, ($Big + $Small * $cv) * $su))
            $nrm.Add([System.Windows.Media.Media3D.Vector3D]::new($cv * $cu, $sv, $cv * $su))
        }
    }
    for ($i = 0; $i -lt $segU; $i++) { for ($j = 0; $j -lt $segV; $j++) {
        $a = $i * ($segV + 1) + $j; $b = $a + $segV + 1
        $idx.Add($a); $idx.Add($a + 1); $idx.Add($b); $idx.Add($a + 1); $idx.Add($b + 1); $idx.Add($b) } }
    $mesh.Positions = $pts; $mesh.Normals = $nrm; $mesh.TriangleIndices = $idx; $mesh
}
function New-Sphere([double]$r, [int]$lat = 24, [int]$lon = 48) {
    $mesh = New-Object "$M3.MeshGeometry3D"
    $pts = New-Object "$M3.Point3DCollection"; $nrm = New-Object "$M3.Vector3DCollection"; $idx = New-Object System.Windows.Media.Int32Collection
    for ($i = 0; $i -le $lat; $i++) { $th = [math]::PI * $i / $lat
        for ($j = 0; $j -le $lon; $j++) { $ph = 2 * [math]::PI * $j / $lon
            $x = [math]::Sin($th) * [math]::Cos($ph); $y = [math]::Cos($th); $z = [math]::Sin($th) * [math]::Sin($ph)
            $pts.Add([System.Windows.Media.Media3D.Point3D]::new($r * $x, $r * $y, $r * $z))
            $nrm.Add([System.Windows.Media.Media3D.Vector3D]::new($x, $y, $z)) } }
    for ($i = 0; $i -lt $lat; $i++) { for ($j = 0; $j -lt $lon; $j++) {
        $a = $i * ($lon + 1) + $j; $b = $a + $lon + 1
        $idx.Add($a); $idx.Add($a + 1); $idx.Add($b); $idx.Add($a + 1); $idx.Add($b + 1); $idx.Add($b) } }
    $mesh.Positions = $pts; $mesh.Normals = $nrm; $mesh.TriangleIndices = $idx; $mesh
}
function New-Material([string]$diffuse, [string]$emissive, [double]$spec = 60) {
    $g = New-Object "$M3.MaterialGroup"
    $g.Children.Add((New-Object "$M3.DiffuseMaterial" (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($diffuse)))))
    $eb = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($emissive))
    $g.Children.Add((New-Object "$M3.EmissiveMaterial" $eb))
    $g.Children.Add((New-Object "$M3.SpecularMaterial" ([System.Windows.Media.Brushes]::White), $spec))
    @{ Material = $g; Emissive = $eb }
}
$group = New-Object "$M3.Model3DGroup"
$spins = @()   # rotations we animate each frame
function Add-Part($mesh, $mat, [double]$tiltX, [double]$tiltZ, $spinAxis, [double]$speed) {
    $tg = New-Object "$M3.Transform3DGroup"
    $tg.Children.Add((New-Object "$M3.RotateTransform3D" (New-Object "$M3.AxisAngleRotation3D" ([System.Windows.Media.Media3D.Vector3D]::new(1,0,0)), $tiltX)))
    $tg.Children.Add((New-Object "$M3.RotateTransform3D" (New-Object "$M3.AxisAngleRotation3D" ([System.Windows.Media.Media3D.Vector3D]::new(0,0,1)), $tiltZ)))
    $spin = New-Object "$M3.AxisAngleRotation3D" $spinAxis, 0
    $tg.Children.Add((New-Object "$M3.RotateTransform3D" $spin))
    $model = New-Object "$M3.GeometryModel3D" $mesh, $mat
    $model.BackMaterial = $mat; $model.Transform = $tg
    $group.Children.Add($model)
    $script:spins += @{ Rot = $spin; Speed = $speed }
}
$V = { param($x, $y, $z) [System.Windows.Media.Media3D.Vector3D]::new($x, $y, $z) }
$cyan   = New-Material "#0A3A48" "#3000E5FF"
$violet = New-Material "#20103A" "#40B388FF"
$coreM  = New-Material "#0A2A38" "#9900E5FF" 100
Add-Part (New-Torus 1.55 0.035 0.82) $cyan.Material   75 0   (& $V 0 1 0) 1.2
Add-Part (New-Torus 1.30 0.045 0.65) $violet.Material 20 30  (& $V 1 0 0) -1.6
Add-Part (New-Torus 1.05 0.030 0.90) $cyan.Material   -40 -20 (& $V 0 0 1) 2.1
Add-Part (New-Torus 0.82 0.020 0.40) $violet.Material 90 0   (& $V 0 1 0) -2.8
$coreScale = New-Object "$M3.ScaleTransform3D" 1, 1, 1
$core = New-Object "$M3.GeometryModel3D" (New-Sphere 0.52), $coreM.Material
$core.Transform = $coreScale
$group.Children.Add($core)
$scene.Content = $group

# --- voice-level bars ---
$bars = @()
for ($i = 0; $i -lt 36; $i++) {
    $r = New-Object System.Windows.Shapes.Rectangle
    $r.Width = 4; $r.Height = 2; $r.Margin = "0,0,3,0"; $r.RadiusX = 2; $r.RadiusY = 2
    $r.VerticalAlignment = "Center"
    $r.Fill = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0, [byte](229 - $i * 2), 255))
    $null = $barsPanel.Children.Add($r); $bars += $r
}

$net = if ($online) { if ($ssid) { $ssid.ToUpper() } else { "CONNECTED" } } else { "OFFLINE" }
$status.Text = "ONLINE  |  NET: $net  |  $($now.ToString('HH:mm'))"

# --- playback + animation loop ---
$player = New-Object System.Windows.Media.MediaPlayer
$script:track = -1; $script:level = 0.0; $script:target = 0.0; $script:frame = 0
$script:lastCue = $null; $script:finished = $false; $script:t0 = [DateTime]::Now
$rand = New-Object Random

$finish = {
    $script:finished = $true
    $fade = New-Object System.Windows.Media.Animation.DoubleAnimation(1, 0, [TimeSpan]::FromSeconds(1.2))
    $fade.BeginTime = [TimeSpan]::FromSeconds(2.5)
    $fade.Add_Completed({ $win.Close() })
    $win.BeginAnimation([System.Windows.Window]::OpacityProperty, $fade)
}
$playNext = {
    $script:track++
    if ($script:track -ge $tracks.Count) { & $finish; return }
    $player.Open([uri]$tracks[$script:track].File)
    $player.Play()
}
$player.Add_MediaEnded({ & $playNext })
$player.Add_MediaFailed({ Write-Log "Playback failed: $($_.ErrorException)"; & $playNext })

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(16)
$timer.Add_Tick({
    $script:frame++
    $speaking = $false
    if (-not $script:finished -and $script:track -ge 0 -and $script:track -lt $tracks.Count) {
        $pos = $player.Position.TotalSeconds
        $cue = $tracks[$script:track].Cues | Where-Object { $pos -ge $_.Start -and $pos -lt $_.End } | Select-Object -First 1
        if ($cue) {
            $speaking = ($pos -lt $cue.End - 0.05)
            if ($cue.Text -ne $script:lastCue) {
                $script:lastCue = $cue.Text
                $caption.Text = $cue.Text
                $caption.BeginAnimation([System.Windows.UIElement]::OpacityProperty,
                    (New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromMilliseconds(300))))
            }
        }
    }
    # fake a syllable rhythm while a sentence is being spoken
    if ($script:frame % 4 -eq 0) { $script:target = if ($speaking) { 0.35 + 0.65 * $rand.NextDouble() } else { 0.0 } }
    $script:level += ($script:target - $script:level) * 0.25
    $lv = $script:level

    $sc = 1 + 0.28 * $lv
    $coreScale.ScaleX = $sc; $coreScale.ScaleY = $sc; $coreScale.ScaleZ = $sc
    $coreM.Emissive.Opacity = 0.45 + 0.55 * $lv
    $glow.Opacity = 0.35 + 0.65 * $lv
    foreach ($sp in $spins) { $sp.Rot.Angle = ($sp.Rot.Angle + $sp.Speed * (1 + 2.5 * $lv)) % 360 }

    $tt = $script:frame / 12.0
    for ($i = 0; $i -lt $bars.Count; $i++) {
        $idle = 2 + 1.5 * (1 + [math]::Sin($tt + $i * 0.5))
        $env  = [math]::Sin([math]::PI * ($i + 1) / ($bars.Count + 1))
        $bars[$i].Height = $idle + $lv * $env * (8 + 20 * $rand.NextDouble())
    }
    if (([DateTime]::Now - $script:t0).TotalMinutes -gt 4) { $win.Close() }   # safety net
})

$win.Add_MouseLeftButtonDown({ $win.DragMove() })
$win.Add_MouseRightButtonUp({ $player.Stop(); $win.Close() })   # right-click to dismiss
$win.Add_Loaded({
    $ease = New-Object System.Windows.Media.Animation.BackEase; $ease.Amplitude = 0.4
    $grow = New-Object System.Windows.Media.Animation.DoubleAnimation(0.92, 1, [TimeSpan]::FromSeconds(0.7)); $grow.EasingFunction = $ease
    $cs = $win.FindName("CardScale")
    $cs.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $grow)
    $cs.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $grow)
    $win.BeginAnimation([System.Windows.Window]::OpacityProperty,
        (New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromSeconds(0.7))))
    $timer.Start()
    & $playNext
})

$null = $win.ShowDialog()
$timer.Stop(); $player.Close()
Remove-Item $audioDir -Recurse -Force -ErrorAction SilentlyContinue