# ==========================================================================
#  N.O.V.A.  DEV  - project briefing
#  Looks at the two git projects you worked on most recently, tells you where
#  they stand, nudges you about housekeeping, and asks a local AI (Ollama)
#  for a sensible next step. Reply in the text box to keep talking.
# ==========================================================================

param([switch]$Precompute)   # -Precompute: work out AI suggestions silently and cache them

# ---------------- Default settings ----------------------------------------
# Override these in settings.ps1 (see settings.example.ps1), not here.
$Title        = "sir"
$ProjectsRoot = "C:\Projects"
$ProjectCount = 2
$OllamaUrl    = "http://localhost:11434/api/generate"
$OllamaModel  = "qwen3.5:9b-q4_K_M"
$NeuralVoice  = "en-GB-SoniaNeural"
$VoiceRate    = "+0%"
$OfflineVoice = "Hazel"
$IdeExe       = Join-Path $env:LOCALAPPDATA "Programs\Antigravity IDE\Antigravity IDE.exe"
$settingsFile = Join-Path $PSScriptRoot "settings.ps1"
if (Test-Path $settingsFile) { . $settingsFile }
# --------------------------------------------------------------------------

$ErrorActionPreference = "Continue"
$LogFile = Join-Path $env:TEMP "nova-dev.log"
function Write-Log($msg) { "$(Get-Date -Format s)  $msg" | Out-File $LogFile -Append -Encoding utf8 }
function Speakable($name) { ($name -replace '[-_]+', ' ').Trim() }
function Plural($n, $word) { if ($n -eq 1) { "1 $word" } else { "$n $($word)s" } }
function Ago([datetime]$dt) {
    $d = (Get-Date) - $dt
    if ($d.TotalMinutes -lt 2)  { return "just now" }
    if ($d.TotalMinutes -lt 60) { return "$(Plural ([int]$d.TotalMinutes) 'minute') ago" }
    if ($d.TotalHours  -lt 24)  { return "$(Plural ([int]$d.TotalHours) 'hour') ago" }
    if ($d.TotalDays   -lt 2)   { return "yesterday" }
    if ($d.TotalDays   -lt 7)   { return "on $($dt.DayOfWeek)" }
    return "$(Plural ([int]$d.TotalDays) 'day') ago"
}
function Invoke-Git($dir) { $out = & git.exe -C $dir @args 2>$null; if ($LASTEXITCODE -eq 0) { $out } else { $null } }
Write-Log "---- NOVA Dev started"

# ---------- 1. Find the two most recently worked-on projects ----------
function Get-LastActive($dir) {
    $times = @()
    $ct = Invoke-Git $dir log -1 --format=%ct
    if ($ct) { $times += [DateTimeOffset]::FromUnixTimeSeconds([long]$ct).LocalDateTime }
    $changed = @(Invoke-Git $dir status --porcelain | Select-Object -First 60)
    $latestFile = $null
    foreach ($l in $changed) {
        $p = Join-Path $dir ($l.Substring(3).Trim('"') -replace '^.* -> ', '')
        if (Test-Path -LiteralPath $p) {
            $t = (Get-Item -LiteralPath $p -Force).LastWriteTime
            $times += $t
            if (-not $latestFile -or $t -gt $latestFile.Time) { $latestFile = @{ Path = $p; Time = $t } }
        }
    }
    if (-not $times) { $times = @((Get-Item $dir).LastWriteTime) }
    @{ Time = ($times | Sort-Object -Descending | Select-Object -First 1); LatestFile = $latestFile }
}

$candidates = foreach ($d in (Get-ChildItem $ProjectsRoot -Directory -ErrorAction SilentlyContinue)) {
    if (Test-Path (Join-Path $d.FullName ".git")) {
        $a = Get-LastActive $d.FullName
        [pscustomobject]@{ Dir = $d.FullName; Name = $d.Name; LastActive = $a.Time; LatestFile = $a.LatestFile }
    }
}
$recent = @($candidates | Sort-Object LastActive -Descending | Select-Object -First $ProjectCount)
Write-Log "Projects: $($recent.Name -join ', ')"

# ---------- 2. Read each project's state ----------
$projects = foreach ($r in $recent) {
    $dir = $r.Dir
    $branch  = Invoke-Git $dir rev-parse --abbrev-ref HEAD
    $last    = Invoke-Git $dir log -1 "--format=%s|%ct"
    $lastMsg = $null; $lastTime = $null
    if ($last) { $parts = $last -split '\|'; $lastMsg = $parts[0]; $lastTime = [DateTimeOffset]::FromUnixTimeSeconds([long]$parts[-1]).LocalDateTime }
    $recentCommits = @(Invoke-Git $dir log -6 "--format=%s (%cr)")
    $status  = @(Invoke-Git $dir status --porcelain)
    $changes = @($status | ForEach-Object { @{ Code = $_.Substring(0, 2).Trim(); Path = ($_.Substring(3).Trim('"') -replace '^.* -> ', '') } })
    $remotes = @(Invoke-Git $dir remote)
    $upstream = Invoke-Git $dir rev-parse --abbrev-ref --symbolic-full-name '@{u}'
    $ahead = 0
    if ($upstream) { $ahead = [int](Invoke-Git $dir rev-list --count '@{u}..HEAD') }
    elseif ($remotes.Count -gt 0) { $ahead = [int](Invoke-Git $dir rev-list --count HEAD) }   # branch never pushed
    $stashes = @(Invoke-Git $dir stash list "--format=%ct|%s")
    $oldStash = $null
    if ($stashes.Count) {
        $oldest = $stashes[-1] -split '\|', 2
        $oldStash = [DateTimeOffset]::FromUnixTimeSeconds([long]$oldest[0]).LocalDateTime
    }
    $shortstat = Invoke-Git $dir diff HEAD --shortstat
    $diff = (Invoke-Git $dir diff HEAD --unified=1 -- . ':(exclude)*lock*' ':(exclude)*.min.*') -join "`n"
    $todos = @(($diff -split "`n") | Where-Object { $_ -match '^\+.*\b(TODO|FIXME|HACK)\b' } | ForEach-Object { $_.Substring(1).Trim() } | Select-Object -First 4)
    # untracked new files: include a peek at their names (content isn't in git diff)
    $newFiles = @($changes | Where-Object { $_.Code -eq '??' } | ForEach-Object { $_.Path })
    # folder holding most of the changes (up to two levels deep); files in the project root don't count
    $topFolder = $changes | ForEach-Object {
                     $isDir = $_.Path.EndsWith('/'); $seg = @($_.Path.TrimEnd('/') -split '/')
                     if (-not $isDir) { $seg = if ($seg.Count -gt 1) { $seg[0..($seg.Count - 2)] } else { @() } }
                     if ($seg.Count) { $seg[0..([math]::Min(1, $seg.Count - 1))] -join '/' } } |
                 Group-Object | Sort-Object Count -Descending | Select-Object -First 1 -ExpandProperty Name

    [pscustomobject]@{
        Name = $r.Name; Dir = $dir; Branch = $branch; LastActive = $r.LastActive
        LatestFile = if ($r.LatestFile) { Split-Path $r.LatestFile.Path -Leaf } else { $null }
        LastMsg = $lastMsg; LastTime = $lastTime; RecentCommits = $recentCommits
        Changes = $changes; NewFiles = $newFiles; TopFolder = $topFolder; ShortStat = $shortstat
        HasRemote = ($remotes.Count -gt 0); Upstream = $upstream; Ahead = $ahead
        Stashes = $stashes.Count; OldStash = $oldStash; Todos = $todos
        Diff = if ($diff.Length -gt 1800) { $diff.Substring(0, 1800) + "`n...(truncated)" } else { $diff }
    }
}

# ---------- 3. The spoken rundown (facts + housekeeping, rule-based) ----------
$now  = Get-Date
$part = if ($now.Hour -lt 12) { "morning" } elseif ($now.Hour -lt 18) { "afternoon" } else { "evening" }
$intro = @("Good $part $Title. Here's where your projects stand.")
if ($projects.Count -eq 0) { $intro = @("Good $part $Title. I couldn't find any git projects in $ProjectsRoot.") }

$projectSpeech = @{}; $nudges = @{}
foreach ($p in $projects) {
    $n = Speakable $p.Name
    $t = @("$n. You were last on it $(Ago $p.LastActive), on the $($p.Branch) branch.")
    if ($p.LastMsg) { $t += "Your last commit was: $($p.LastMsg.TrimEnd('.'))." }
    if ($p.Changes.Count -gt 0) {
        $t += "There $(if($p.Changes.Count -eq 1){'is'}else{'are'}) $(Plural $p.Changes.Count 'change') you haven't committed yet."
    } else { $t += "Everything is committed." }
    $projectSpeech[$p.Name] = $t -join " "

    $nl = @()
    if ($p.Ahead -gt 0 -and $p.Upstream) { $nl += "$(Plural $p.Ahead 'commit') on $n $(if($p.Ahead -eq 1){"hasn't"}else{"haven't"}) been pushed yet." }
    elseif ($p.Ahead -gt 0)              { $nl += "The $($p.Branch) branch of $n has never been pushed to the remote." }
    if (-not $p.HasRemote)               { $nl += "$n isn't backed up to any remote at all, which is a bit risky." }
    if ($p.Changes.Count -gt 0 -and ((Get-Date) - $p.LastActive).TotalDays -ge 2) { $nl += "Those uncommitted changes on $n have been sitting there for a while. It might be worth committing them." }
    if ($p.OldStash -and ((Get-Date) - $p.OldStash).TotalDays -ge 7) { $nl += "There's also a stash on $n from $(Ago $p.OldStash) that you may have forgotten about." }
    $nudges[$p.Name] = $nl
}

# ---------- 4. Ask the local AI (runs in the background) ----------
Add-Type -AssemblyName System.Net.Http
$http = New-Object System.Net.Http.HttpClient
$http.Timeout = [TimeSpan]::FromSeconds(240)

function Get-Context {
    ($projects | ForEach-Object {
        @"
PROJECT: $($_.Name)
Branch: $($_.Branch) | Last active: $(Ago $_.LastActive) | Unpushed commits: $($_.Ahead) | Stashes: $($_.Stashes)
Recent commits:
$(($_.RecentCommits | Select-Object -First 4 | ForEach-Object { "- $_" }) -join "`n")
Uncommitted files ($($_.Changes.Count)): $((($_.Changes | Select-Object -First 15 | ForEach-Object { "$($_.Code) $($_.Path)" }) -join ', '))
$($_.ShortStat)
New TODOs: $($_.Todos -join ' | ')
Diff of uncommitted work:
$($_.Diff)
"@
    }) -join "`n`n=====`n`n"
}

function Start-Ollama($prompt, [switch]$Json) {
    $body = @{ model = $OllamaModel; prompt = $prompt; stream = $false; think = $false; keep_alive = "15m"
               options = @{ temperature = 0.4; num_ctx = 4096 } }
    if ($Json) {   # strict structure: every project gets a next_step, plus one question
        $body.format = @{ type = "object"; required = @("projects", "question")
            properties = @{
                projects = @{ type = "array"; minItems = $projects.Count; maxItems = $projects.Count
                    items = @{ type = "object"; required = @("name", "next_step")
                        properties = @{ name = @{ type = "string"; enum = @($projects.Name) }; next_step = @{ type = "string" } } } }
                question = @{ type = "string" } } }
    }
    $content = New-Object System.Net.Http.StringContent(($body | ConvertTo-Json -Depth 12), [Text.Encoding]::UTF8, "application/json")
    $http.PostAsync($OllamaUrl, $content)
}

function Read-OllamaResult($task) {
    if ($task.IsFaulted -or $task.IsCanceled) { throw "Ollama request failed: $($task.Exception.InnerException.Message)" }
    $resp = $task.Result
    if (-not $resp.IsSuccessStatusCode) { throw "Ollama returned $([int]$resp.StatusCode)" }
    ($resp.Content.ReadAsStringAsync().Result | ConvertFrom-Json).response
}
$aiPrompt = @"
You are NOVA, a calm, sharp British assistant for a software developer you call "$Title".
Below is the current git state of the developer's two most recent projects.
For each project, suggest ONE concrete next step based on what they were actually doing
(be specific about the feature or task from the commits and diff; don't be generic,
don't repeat the stats). Then ask ONE short, useful question that helps $Title decide what
to work on right now. Keep every sentence short and natural to speak aloud: no code, no
markdown. NEVER mention file names, file extensions or paths: refer to the work by the
project name and what the feature does (say "the checkout redesign plan", not a .md file name).

Reply ONLY with JSON in this shape:
{"projects":[{"name":"<exact project name>","next_step":"<1-2 sentences>"}],"question":"<one sentence>"}

$(Get-Context)
"@
# Cache: if nothing changed since the last analysis, reuse it instantly
$stateKey = "v3#" + ($projects | ForEach-Object { "$($_.Name)|$(Invoke-Git $_.Dir rev-parse HEAD)|$($_.ShortStat)|$(($_.Changes | ForEach-Object { $_.Code + $_.Path }) -join ',')" }) -join "#"
$cacheFile = Join-Path $env:LOCALAPPDATA "Nova\dev-cache.json"
$script:cachedAi = $null
try { if (Test-Path $cacheFile) { $cj = Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json; if ($cj.key -eq $stateKey) { $script:cachedAi = $cj.response } } } catch {}
function Save-AiCache($raw) {
    try { New-Item -ItemType Directory (Split-Path $cacheFile) -Force | Out-Null
          [IO.File]::WriteAllText($cacheFile, (@{ key = $stateKey; response = $raw; time = (Get-Date -Format s) } | ConvertTo-Json)) } catch {}
}

if ($Precompute) {
    if ($script:cachedAi) { Write-Log "Precompute: cache already fresh"; exit }
    if (-not $projects.Count) { exit }
    try {
        $t = Start-Ollama $aiPrompt -Json
        $t.Wait() | Out-Null
        $raw = Read-OllamaResult $t
        Save-AiCache $raw
        Write-Log "Precompute: cached new suggestions"
    } catch { Write-Log "Precompute failed: $_" }
    exit
}

$script:aiTask = if ($projects.Count -and -not $script:cachedAi) { Start-Ollama $aiPrompt -Json } else { $null }
$script:aiHandled = $false
$script:replyTask = $null
$script:chat = New-Object System.Collections.Generic.List[string]

# ---------- 5. Speech queue (edge-tts in parallel, offline fallback) ----------
$audioDir = Join-Path $env:TEMP "nova_dev_audio"
Remove-Item $audioDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $audioDir | Out-Null
$script:py = $null
foreach ($c in @("python", "py")) {
    $cmd = Get-Command $c -ErrorAction SilentlyContinue
    if ($cmd) { $exe = & $cmd.Source -c "import sys, edge_tts; print(sys.executable)" 2>$null
                if ($LASTEXITCODE -eq 0 -and $exe) { $script:py = $exe.Trim(); break } }
}
$script:queue = New-Object System.Collections.ArrayList
$script:qn = 0
function Add-Speech([string]$text) {
    if (-not $text) { return }
    $base = Join-Path $audioDir ("s{0:D3}" -f $script:qn++)
    $item = @{ Text = $text; Base = $base; Proc = $null; File = $null; Cues = $null }
    if ($script:py) {
        [IO.File]::WriteAllText("$base.txt", $text)
        $item.Proc = Start-Process $script:py -ArgumentList @("-m", "edge_tts", "--voice", $NeuralVoice, "--rate=$VoiceRate",
                       "-f", "`"$base.txt`"", "--write-media", "`"$base.mp3`"", "--write-subtitles", "`"$base.srt`"") -WindowStyle Hidden -PassThru
    }
    [void]$script:queue.Add($item)
}
function Complete-Speech($item) {
    # returns $true when the item is ready to play (or should be skipped)
    if ($item.File -or $item.Skip) { return $true }
    if ($item.Proc -and -not $item.Proc.HasExited) { return $false }
    $mp3 = "$($item.Base).mp3"
    if ($item.Proc -and (Test-Path $mp3) -and (Get-Item $mp3).Length -gt 1000) {
        $cues = @(); $fmt = 'hh\:mm\:ss\,fff'
        foreach ($block in ((Get-Content "$($item.Base).srt" -Raw -Encoding UTF8) -split "(\r?\n){2,}")) {
            $ls = @($block -split "\r?\n" | Where-Object { $_.Trim() })
            if ($ls.Count -ge 3 -and $ls[1] -match '(\S+)\s*-->\s*(\S+)') {
                $cues += @{ Start = [TimeSpan]::ParseExact($matches[1], $fmt, $null).TotalSeconds
                            End   = [TimeSpan]::ParseExact($matches[2], $fmt, $null).TotalSeconds
                            Text  = ($ls[2..($ls.Count - 1)] -join " ") }
            }
        }
        $item.File = $mp3; $item.Cues = $cues
    } else {
        try {   # offline fallback
            Add-Type -AssemblyName System.Speech
            $ss = New-Object System.Speech.Synthesis.SpeechSynthesizer
            $v = $ss.GetInstalledVoices() | Where-Object { $_.VoiceInfo.Name -like "*$OfflineVoice*" } | Select-Object -First 1
            if ($v) { $ss.SelectVoice($v.VoiceInfo.Name) }
            $wav = "$($item.Base).wav"
            $ss.SetOutputToWaveFile($wav); $ss.Speak($item.Text); $ss.SetOutputToNull(); $ss.Dispose()
            $item.File = $wav; $item.Cues = @(@{ Start = 0; End = 9999; Text = $item.Text })
        } catch { $item.Skip = $true }
    }
    return $true
}

Add-Speech ($intro -join " ")
foreach ($p in $projects) { Add-Speech $projectSpeech[$p.Name] }
$allNudges = @($projects | ForEach-Object { $nudges[$_.Name] } | Where-Object { $_ })
if ($allNudges.Count) { Add-Speech ((@("A bit of housekeeping.") + $allNudges) -join " ") }
$script:thinkingLine = $script:queue.Count
Add-Speech "Give me a moment while I look at what you were working on."

# ---------- 6. Window ----------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

function Card-Xaml($i) {
@"
<Border x:Name="Card$i" CornerRadius="12" Background="#1400E5FF" BorderBrush="#3300E5FF" BorderThickness="1" Padding="14,10" Margin="0,0,0,10">
  <StackPanel>
    <DockPanel>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
        <Button x:Name="Push$i" Content="Push" Style="{StaticResource Btn}" Visibility="Collapsed" Margin="0,0,6,0"/>
        <Button x:Name="Open$i" Content="Open in Antigravity" Style="{StaticResource Btn}"/>
      </StackPanel>
      <TextBlock x:Name="Name$i" Foreground="#EAFBFF" FontFamily="Segoe UI Semibold" FontSize="17"/>
    </DockPanel>
    <TextBlock x:Name="Meta$i" Foreground="#7FB8C8" FontFamily="Segoe UI" FontSize="12" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
    <TextBlock x:Name="Badges$i" Foreground="#FFC870" FontFamily="Consolas" FontSize="11.5" Margin="0,5,0,0"/>
    <TextBlock x:Name="Next$i" Foreground="#C8F6FF" FontFamily="Segoe UI" FontStyle="Italic" FontSize="13" TextWrapping="Wrap" Margin="0,7,0,0" Text="Thinking about a next step..."/>
  </StackPanel>
</Border>
"@
}

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="880" SizeToContent="Height" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="True" Title="NOVA Dev" Opacity="0">
  <Window.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#00E5FF"/><Setter Property="FontFamily" Value="Segoe UI"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="#1A00E5FF" BorderBrush="#6600E5FF" BorderThickness="1" CornerRadius="7" Padding="11,5">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#4000E5FF"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Border x:Name="Shell" CornerRadius="20" BorderThickness="1" Padding="18" Margin="20" RenderTransformOrigin="0.5,0.5">
    <Border.RenderTransform><ScaleTransform x:Name="CardScale" ScaleX="0.94" ScaleY="0.94"/></Border.RenderTransform>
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
      <Grid.ColumnDefinitions><ColumnDefinition Width="200"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel VerticalAlignment="Top">
        <Grid Width="200" Height="200" Margin="-10,-6,0,0">
          <Ellipse x:Name="Glow" Margin="20">
            <Ellipse.Fill>
              <RadialGradientBrush>
                <GradientStop Color="#6600E5FF" Offset="0"/><GradientStop Color="#2200A0FF" Offset="0.5"/><GradientStop Color="#0000E5FF" Offset="1"/>
              </RadialGradientBrush>
            </Ellipse.Fill>
          </Ellipse>
          <Viewport3D x:Name="View" ClipToBounds="False">
            <Viewport3D.Camera><PerspectiveCamera Position="0,0.4,6" LookDirection="0,-0.4,-6" UpDirection="0,1,0" FieldOfView="40"/></Viewport3D.Camera>
            <ModelVisual3D><ModelVisual3D.Content><Model3DGroup>
              <AmbientLight Color="#404850"/><DirectionalLight Color="#FFFFFF" Direction="-1,-1,-2"/><PointLight Color="#00E5FF" Position="0,0,2.5"/>
            </Model3DGroup></ModelVisual3D.Content></ModelVisual3D>
            <ModelVisual3D x:Name="Scene"/>
          </Viewport3D>
        </Grid>
        <StackPanel x:Name="Bars" Orientation="Horizontal" Height="30" HorizontalAlignment="Center" Margin="0,4,0,0"/>
        <TextBlock x:Name="AiState" Foreground="#5FA8B8" FontFamily="Consolas" FontSize="11" HorizontalAlignment="Center" Margin="0,8,0,0"/>
      </StackPanel>

      <StackPanel Grid.Column="1" Margin="10,0,4,0">
        <DockPanel>
          <Button x:Name="Close" DockPanel.Dock="Right" Content="&#x2715;" Style="{StaticResource Btn}" VerticalAlignment="Top"/>
          <StackPanel>
            <TextBlock Text="N  O  V  A   &#x00B7;   D E V" FontFamily="Segoe UI Light" FontSize="26">
              <TextBlock.Foreground>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#00E5FF" Offset="0"/><GradientStop Color="#B388FF" Offset="1"/></LinearGradientBrush>
              </TextBlock.Foreground>
              <TextBlock.Effect><DropShadowEffect Color="#00E5FF" BlurRadius="12" ShadowDepth="0" Opacity="0.7"/></TextBlock.Effect>
            </TextBlock>
            <TextBlock x:Name="Status" Foreground="#5FA8B8" FontFamily="Consolas" FontSize="11" Margin="3,0,0,10"/>
          </StackPanel>
        </DockPanel>
        $(Card-Xaml 0)
        $(Card-Xaml 1)
        <TextBlock x:Name="Caption" Foreground="#EAFBFF" FontFamily="Segoe UI" FontSize="15" TextWrapping="Wrap" MinHeight="42" Margin="2,2,0,8"/>
        <Border CornerRadius="10" Background="#14B388FF" BorderBrush="#33B388FF" BorderThickness="1" Padding="12,8">
          <StackPanel>
            <TextBlock x:Name="Question" Foreground="#E2D4FF" FontFamily="Segoe UI Semibold" FontSize="14" TextWrapping="Wrap" Text="..."/>
            <DockPanel Margin="0,8,0,0">
              <Button x:Name="Send" DockPanel.Dock="Right" Content="Reply" Style="{StaticResource Btn}" Margin="8,0,0,0"/>
              <TextBox x:Name="Reply" Background="#22000000" Foreground="#EAFBFF" CaretBrush="#00E5FF" BorderBrush="#5500E5FF"
                       FontFamily="Segoe UI" FontSize="13" Padding="6,4" VerticalContentAlignment="Center"/>
            </DockPanel>
          </StackPanel>
        </Border>
      </StackPanel>
    </Grid>
  </Border>
</Window>
"@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
function F($n) { $win.FindName($n) }
$caption = F "Caption"; $status = F "Status"; $glow = F "Glow"; $scene = F "Scene"; $barsPanel = F "Bars"
$question = F "Question"; $replyBox = F "Reply"; $sendBtn = F "Send"; $aiState = F "AiState"
$status.Text = "PROJECTS: $($ProjectsRoot.ToUpper())  |  BRAIN: $($OllamaModel.ToUpper())  |  $($now.ToString('HH:mm'))"
$aiState.Text = "ANALYSING..."

# fill project cards
for ($i = 0; $i -lt 2; $i++) {
    if ($i -ge $projects.Count) { (F "Card$i").Visibility = "Collapsed"; continue }
    $p = $projects[$i]
    (F "Name$i").Text = $p.Name
    $meta = "$($p.Branch)  ·  active $(Ago $p.LastActive)"
    if ($p.LastMsg) { $meta += "  ·  last commit: `"$($p.LastMsg)`"" }
    (F "Meta$i").Text = $meta
    $badges = @()
    if ($p.Changes.Count) { $badges += "$($p.Changes.Count) uncommitted" }
    if ($p.ShortStat)     { $badges += ($p.ShortStat.Trim() -replace ' changed', '' -replace 'insertions?\(\+\)', '+' -replace 'deletions?\(-\)', '-') }
    if ($p.Ahead)         { $badges += "$($p.Ahead) unpushed" }
    if ($p.Stashes)       { $badges += "$(Plural $p.Stashes 'stash')" }
    if (-not $p.HasRemote){ $badges += "no remote" }
    if ($p.Todos.Count)   { $badges += "$($p.Todos.Count) new TODO" }
    (F "Badges$i").Text = if ($badges) { "● " + ($badges -join "   ● ") } else { "● clean" }
    $open = F "Open$i"; $open.Tag = $i
    $open.Add_Click({
        $pp = $projects[[int]$this.Tag]
        if (Test-Path $IdeExe) { Start-Process $IdeExe -ArgumentList "`"$($pp.Dir)`"" } else { Start-Process explorer.exe $pp.Dir }
        Write-Log "Opened $($pp.Name)"
    })
    if ($p.Ahead -gt 0 -and $p.HasRemote) {
        $push = F "Push$i"; $push.Visibility = "Visible"; $push.Tag = $i
        $push.Content = "Push $($p.Ahead)"
        $push.Add_Click({
            $btn = $this; $pp = $projects[[int]$btn.Tag]
            $btn.IsEnabled = $false; $btn.Content = "Pushing..."
            $args2 = if ($pp.Upstream) { "-C `"$($pp.Dir)`" push" } else { "-C `"$($pp.Dir)`" push -u origin `"$($pp.Branch)`"" }
            $script:pushes += ,@{ Proc = (Start-Process git -ArgumentList $args2 -WindowStyle Hidden -PassThru); Btn = $btn; Name = $pp.Name }
            Write-Log "Push started: $($pp.Name)"
        })
    }
}
$script:pushes = @()

$wa = [System.Windows.SystemParameters]::WorkArea
$win.Left = $wa.Right - $win.Width - 4
$win.Top  = $wa.Top + 4

# --- 3D orb (same as NOVA) ---
$M3 = "System.Windows.Media.Media3D"
function New-Torus([double]$Big, [double]$Small, [double]$arc = 1.0, [int]$segU = 72, [int]$segV = 12) {
    $mesh = New-Object "$M3.MeshGeometry3D"
    $pts = New-Object "$M3.Point3DCollection"; $nrm = New-Object "$M3.Vector3DCollection"; $idx = New-Object System.Windows.Media.Int32Collection
    for ($i = 0; $i -le $segU; $i++) { $u = 2 * [math]::PI * $arc * $i / $segU
        for ($j = 0; $j -le $segV; $j++) { $v = 2 * [math]::PI * $j / $segV
            $cv = [math]::Cos($v); $sv = [math]::Sin($v); $cu = [math]::Cos($u); $su = [math]::Sin($u)
            $pts.Add([System.Windows.Media.Media3D.Point3D]::new(($Big + $Small * $cv) * $cu, $Small * $sv, ($Big + $Small * $cv) * $su))
            $nrm.Add([System.Windows.Media.Media3D.Vector3D]::new($cv * $cu, $sv, $cv * $su)) } }
    for ($i = 0; $i -lt $segU; $i++) { for ($j = 0; $j -lt $segV; $j++) {
        $a = $i * ($segV + 1) + $j; $b = $a + $segV + 1
        $idx.Add($a); $idx.Add($a + 1); $idx.Add($b); $idx.Add($a + 1); $idx.Add($b + 1); $idx.Add($b) } }
    $mesh.Positions = $pts; $mesh.Normals = $nrm; $mesh.TriangleIndices = $idx; $mesh
}
function New-Sphere([double]$rad, [int]$lat = 24, [int]$lon = 48) {
    $mesh = New-Object "$M3.MeshGeometry3D"
    $pts = New-Object "$M3.Point3DCollection"; $nrm = New-Object "$M3.Vector3DCollection"; $idx = New-Object System.Windows.Media.Int32Collection
    for ($i = 0; $i -le $lat; $i++) { $th = [math]::PI * $i / $lat
        for ($j = 0; $j -le $lon; $j++) { $ph = 2 * [math]::PI * $j / $lon
            $x = [math]::Sin($th) * [math]::Cos($ph); $y = [math]::Cos($th); $z = [math]::Sin($th) * [math]::Sin($ph)
            $pts.Add([System.Windows.Media.Media3D.Point3D]::new($rad * $x, $rad * $y, $rad * $z))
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
$spins = @()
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
$cyan = New-Material "#0A3A48" "#3000E5FF"; $violet = New-Material "#20103A" "#40B388FF"; $coreM = New-Material "#0A2A38" "#9900E5FF" 100
Add-Part (New-Torus 1.55 0.035 0.82) $cyan.Material   75 0    (& $V 0 1 0) 1.2
Add-Part (New-Torus 1.30 0.045 0.65) $violet.Material 20 30   (& $V 1 0 0) -1.6
Add-Part (New-Torus 1.05 0.030 0.90) $cyan.Material   -40 -20 (& $V 0 0 1) 2.1
Add-Part (New-Torus 0.82 0.020 0.40) $violet.Material 90 0    (& $V 0 1 0) -2.8
$coreScale = New-Object "$M3.ScaleTransform3D" 1, 1, 1
$core = New-Object "$M3.GeometryModel3D" (New-Sphere 0.52), $coreM.Material
$core.Transform = $coreScale; $group.Children.Add($core); $scene.Content = $group

$bars = @()
for ($i = 0; $i -lt 24; $i++) {
    $r = New-Object System.Windows.Shapes.Rectangle
    $r.Width = 4; $r.Height = 2; $r.Margin = "0,0,3,0"; $r.RadiusX = 2; $r.RadiusY = 2; $r.VerticalAlignment = "Center"
    $r.Fill = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0, [byte](229 - $i * 3), 255))
    $null = $barsPanel.Children.Add($r); $bars += $r
}

# ---------- 7. Handling AI results and replies ----------

function Handle-AiResult($fromCache) {
    try {
        $raw = if ($fromCache) { $fromCache } else { Read-OllamaResult $script:aiTask }
        if ($fromCache) { Write-Log "AI (cached): $raw" } else { Write-Log "AI: $raw"; Save-AiCache $raw }
        $j = $raw | ConvertFrom-Json
        $speak = @()
        for ($i = 0; $i -lt $projects.Count; $i++) {
            $p = $projects[$i]
            $match = $j.projects | Where-Object { $_.name -eq $p.Name } | Select-Object -First 1
            if (-not $match -and $j.projects.Count -gt $i) { $match = $j.projects[$i] }
            if (-not $match.next_step) { (F "Next$i").Text = "" }
            if ($match.next_step) {
                (F "Next$i").Text = "→ " + $match.next_step
                $speak += "For $(Speakable $p.Name), $($match.next_step.Substring(0,1).ToLower() + $match.next_step.Substring(1))"
            }
        }
        $q = if ($j.question) { $j.question } else { "Which one are we tackling first, $Title?" }
        $question.Text = $q
        $script:chat.Add("NOVA: $q")
        $aiState.Text = "READY"
        Add-Speech ((@("Right, here's what I'd suggest.") + $speak) -join " ")
        Add-Speech $q
    } catch {
        Write-Log "AI failed: $_"
        $aiState.Text = "AI OFFLINE"
        for ($i = 0; $i -lt $projects.Count; $i++) { (F "Next$i").Text = "(AI suggestion unavailable. Is Ollama running?)" }
        $names = ($projects | ForEach-Object { Speakable $_.Name }) -join " or "
        $q = "Which one are we tackling first, $names?"
        $question.Text = $q
        Add-Speech "I couldn't reach my AI brain just now, so no suggestions this time. $q"
    }
}
function Send-Reply {
    $text = $replyBox.Text.Trim()
    if (-not $text -or $script:replyTask) { return }
    $replyBox.Text = ""; $sendBtn.IsEnabled = $false; $aiState.Text = "THINKING..."
    $script:chat.Add("$($Title.ToUpper()): $text")
    $question.Text = "You: $text"
    Write-Log "Reply: $text"
    $prompt = @"
You are NOVA, a calm, sharp British assistant for a software developer you call "$Title".
Project context:
$(Get-Context)

Conversation so far:
$($script:chat -join "`n")

Respond to $Title's last message in at most three short sentences, natural to speak aloud,
no markdown, no code. Be specific and practical.
"@
    $script:replyTask = Start-Ollama $prompt
    $script:lastInteraction = Get-Date
}
$sendBtn.Add_Click({ Send-Reply })
$replyBox.Add_KeyDown({ if ($_.Key -eq "Return") { Send-Reply } })
$replyBox.Add_GotFocus({ $script:lastInteraction = Get-Date })

# ---------- 8. Playback + animation loop ----------
$player = New-Object System.Windows.Media.MediaPlayer
$script:qi = 0; $script:playing = $null; $script:level = 0.0; $script:target = 0.0; $script:frame = 0
$script:lastCue = $null; $script:lastInteraction = Get-Date
$rand = New-Object Random

$player.Add_MediaEnded({ $script:playing = $null; $script:qi++ })
$player.Add_MediaFailed({ Write-Log "Playback failed: $($_.ErrorException)"; $script:playing = $null; $script:qi++ })

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(16)
$timer.Add_Tick({
    $script:frame++

    # AI result arrived?
    if ($script:cachedAi -and -not $script:aiHandled) {
        $script:aiHandled = $true
        if ($script:queue.Count -gt $script:thinkingLine) { $script:queue[$script:thinkingLine].Skip = $true }
        Handle-AiResult $script:cachedAi
    }
    if ($script:aiTask -and -not $script:aiHandled -and $script:aiTask.IsCompleted) {
        $script:aiHandled = $true
        # drop the "give me a moment" line if we haven't said it yet
        if ($script:qi -le $script:thinkingLine -and $script:queue.Count -gt $script:thinkingLine) { $script:queue[$script:thinkingLine].Skip = $true }
        Handle-AiResult
    }
    if ($script:replyTask -and $script:replyTask.IsCompleted) {
        try   { $ans = (Read-OllamaResult $script:replyTask).Trim(); $script:chat.Add("NOVA: $ans"); $question.Text = $ans; Add-Speech $ans; $aiState.Text = "READY" }
        catch { $question.Text = "Sorry $Title, I lost my train of thought there."; $aiState.Text = "AI OFFLINE" }
        $script:replyTask = $null; $sendBtn.IsEnabled = $true; $script:lastInteraction = Get-Date
    }
    # finished pushes?
    foreach ($pu in @($script:pushes)) {
        if ($pu.Proc.HasExited) {
            $ok = $pu.Proc.ExitCode -eq 0
            $pu.Btn.Content = if ($ok) { "Pushed ✓" } else { "Push failed" }
            Add-Speech $(if ($ok) { "$(Speakable $pu.Name) is pushed." } else { "The push for $(Speakable $pu.Name) didn't go through. You may need to pull first." })
            Write-Log "Push $($pu.Name) exit $($pu.Proc.ExitCode)"
            $script:pushes = @($script:pushes | Where-Object { $_ -ne $pu })
        }
    }

    # speech queue
    if (-not $script:playing -and $script:qi -lt $script:queue.Count) {
        $item = $script:queue[$script:qi]
        if ($item.Skip) { $script:qi++ }
        elseif (Complete-Speech $item) {
            if ($item.Skip) { $script:qi++ }
            else { $script:playing = $item; $script:lastCue = $null; $player.Open([uri]$item.File); $player.Play() }
        }
    }

    $speaking = $false
    if ($script:playing) {
        $pos = $player.Position.TotalSeconds
        $cue = $script:playing.Cues | Where-Object { $pos -ge $_.Start -and $pos -lt $_.End } | Select-Object -First 1
        if ($cue) {
            $speaking = $true
            if ($cue.Text -ne $script:lastCue) {
                $script:lastCue = $cue.Text; $caption.Text = $cue.Text
                $caption.BeginAnimation([System.Windows.UIElement]::OpacityProperty,
                    (New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromMilliseconds(300))))
            }
        }
        $script:lastInteraction = Get-Date
    }
    $thinking = ($script:aiTask -and -not $script:aiHandled) -or $script:replyTask

    if ($script:frame % 4 -eq 0) { $script:target = if ($speaking) { 0.35 + 0.65 * $rand.NextDouble() } elseif ($thinking) { 0.15 + 0.15 * [math]::Sin($script:frame / 10.0) } else { 0.0 } }
    $script:level += ($script:target - $script:level) * 0.25
    $lv = $script:level
    $sc = 1 + 0.28 * $lv
    $coreScale.ScaleX = $sc; $coreScale.ScaleY = $sc; $coreScale.ScaleZ = $sc
    $coreM.Emissive.Opacity = 0.45 + 0.55 * $lv
    $glow.Opacity = 0.35 + 0.65 * $lv
    $boost = if ($thinking) { 2.0 } else { 1.0 }
    foreach ($sp in $spins) { $sp.Rot.Angle = ($sp.Rot.Angle + $sp.Speed * $boost * (1 + 2.5 * $lv)) % 360 }
    $tt = $script:frame / 12.0
    for ($i = 0; $i -lt $bars.Count; $i++) {
        $idle = 2 + 1.5 * (1 + [math]::Sin($tt + $i * 0.5))
        $env  = [math]::Sin([math]::PI * ($i + 1) / ($bars.Count + 1))
        $bars[$i].Height = $idle + $lv * $env * (8 + 20 * $rand.NextDouble())
    }

    # close itself after 3 idle minutes
    if (-not $thinking -and -not $script:playing -and $script:qi -ge $script:queue.Count -and
        -not $replyBox.IsKeyboardFocused -and ((Get-Date) - $script:lastInteraction).TotalMinutes -gt 3) { $win.Close() }
})

$win.Add_MouseLeftButtonDown({ if ($_.OriginalSource -isnot [System.Windows.Controls.TextBox]) { try { $win.DragMove() } catch {} } })
(F "Close").Add_Click({ $win.Close() })
$win.Add_Loaded({
    $ease = New-Object System.Windows.Media.Animation.BackEase; $ease.Amplitude = 0.4
    $grow = New-Object System.Windows.Media.Animation.DoubleAnimation(0.94, 1, [TimeSpan]::FromSeconds(0.7)); $grow.EasingFunction = $ease
    $cs = F "CardScale"
    $cs.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $grow)
    $cs.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $grow)
    $win.BeginAnimation([System.Windows.Window]::OpacityProperty,
        (New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, [TimeSpan]::FromSeconds(0.7))))
    $timer.Start()
})

$null = $win.ShowDialog()
$timer.Stop(); $player.Close(); $http.Dispose()
Remove-Item $audioDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Log "---- NOVA Dev closed"
