<#
.SYNOPSIS
    Day and Night Look Switcher - Light by day, dark by night: switches the Windows look, wallpaper and theme at the times you choose.

.DESCRIPTION
    PowerShell/WPF tool for switching the Windows light and dark look, wallpaper and theme at set times.

    You set up a day look and a night look: light or dark for apps, light or dark for Windows itself
    (the taskbar and Start), a wallpaper and, if you like, a Windows theme file. The night look comes
    on at a time you choose or at sunset (worked out on this PC from where you live), and the day
    look at a set time or at sunrise.
    Switching is done by a task in Windows Task Scheduler that runs this script with -Apply at each
    switch time and when you sign in, so it works with the app closed.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Day and Night Look Switcher v<version>\" release folders, their zips and
                                        "Day and Night Look Switcher.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Day and Night Look Switcher

.PARAMETER Apply
    No window: put on the look that's due now, set the task for the next switch, and stop.
    This is what the scheduled task runs.

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1; the window needs an STA thread (WPF needs it).
#>

#Requires -Version 5.1
[CmdletBinding()]
param([switch]$Apply)

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Day and Night Look Switcher v<version>".
$script:AppName     = 'Day and Night Look Switcher'
$script:AppVersion  = '1.04'
$script:Description = 'PowerShell/WPF tool for switching the Windows light and dark look, wallpaper and theme at set times'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Day-And-Night-Look-Switcher'
$script:IsPrivate   = $false
$script:AppId       = 'jason4bury.Day-And-Night-Look-Switcher'   # taskbar ID; the shortcut made by New-DayAndNightLookSwitcherShortcut.ps1 uses the same one
$script:TaskName    = if ($env:DNL_TASK_NAME) { $env:DNL_TASK_NAME } else { 'Day and Night Look Switcher' }   # DNL_TASK_NAME: tests use their own task

# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA (-Apply has no window, so it needn't).
if (-not $Apply -and [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

if (-not $Apply) {
    try {
        Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
        [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
    } catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }
}

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# %APPDATA%\<App Name>, never inside Source\ or a release folder. DNL_DATA_DIR overrides it (for tests). #>
    if ($env:DNL_DATA_DIR) { return $env:DNL_DATA_DIR }
    return (Join-Path $env:APPDATA $script:AppName)
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:HistoryPath  = Join-Path $script:DataDir 'switches.log'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look           = 'Light'      # this app's own look: Light, Dark or System
        Mode           = 'Times'      # Times (set times) or Sun (sunrise and sunset)
        DayAt          = '07:00'
        NightAt        = '19:00'
        Place          = ''           # a place from the list, or '' with Lat/Lon typed in
        Lat            = ''
        Lon            = ''
        RiseOffset     = '0'          # minutes after sunrise (minus: before)
        SetOffset      = '0'          # minutes after sunset (minus: before)
        Auto           = 'False'      # the scheduled task is on
        DayApps        = 'Light'      # Light, Dark or Leave
        DaySystem      = 'Light'
        NightApps      = 'Dark'
        NightSystem    = 'Dark'
        DayWallpaper   = ''
        NightWallpaper = ''
        DayTheme       = ''
        NightTheme     = ''
        LastPhase      = ''           # Day or Night, the look last put on
        HoldPhase      = ''           # kept on by Day look now / Night look now ...
        HoldUntil      = ''           # ... until this time (yyyy-MM-dd HH:mm)
        Window         = ''
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}
$script:Settings = Get-AppSetting
$script:UK  = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
$script:Inv = [Globalization.CultureInfo]::InvariantCulture

#region ENGINE
# ---------------------------------------------------------------------------
#  When: set times, or sunrise and sunset worked out here (no internet)
# ---------------------------------------------------------------------------
# Places for sunrise and sunset (latitude, longitude). Anywhere else: type its latitude and longitude.
$script:Places = [ordered]@{
    'Aberdeen' = '57.1497,-2.0943'; 'Belfast' = '54.5973,-5.9301'; 'Birmingham' = '52.4862,-1.8904'; 'Bristol' = '51.4545,-2.5879'
    'Cardiff' = '51.4816,-3.1791'; 'Edinburgh' = '55.9533,-3.1883'; 'Glasgow' = '55.8642,-4.2518'; 'Inverness' = '57.4778,-4.2247'
    'Leeds' = '53.8008,-1.5491'; 'Liverpool' = '53.4084,-2.9916'; 'London' = '51.5074,-0.1278'; 'Manchester' = '53.4808,-2.2426'
    'Newcastle' = '54.9783,-1.6178'; 'Norwich' = '52.6309,1.2974'; 'Plymouth' = '50.3755,-4.1427'; 'Southampton' = '50.9097,-1.4044'
    'Dublin' = '53.3498,-6.2603'; 'Amsterdam' = '52.3676,4.9041'; 'Berlin' = '52.5200,13.4050'; 'Madrid' = '40.4168,-3.7038'
    'Oslo' = '59.9139,10.7522'; 'Paris' = '48.8566,2.3522'; 'Rome' = '41.9028,12.4964'; 'Stockholm' = '59.3293,18.0686'
    'Cape Town' = '-33.9249,18.4241'; 'Dubai' = '25.2048,55.2708'; 'Delhi' = '28.6139,77.2090'; 'Singapore' = '1.3521,103.8198'
    'Tokyo' = '35.6762,139.6503'; 'Sydney' = '-33.8688,151.2093'; 'Melbourne' = '-37.8136,144.9631'; 'Auckland' = '-36.8485,174.7633'
    'Chicago' = '41.8781,-87.6298'; 'Los Angeles' = '34.0522,-118.2437'; 'New York' = '40.7128,-74.0060'; 'Toronto' = '43.6532,-79.3832'
}

function Get-Now {
    <# Now (DNL_NOW sets a made-up time, yyyy-MM-dd HH:mm, for tests and screenshots). #>
    if ($env:DNL_NOW) { $d = [datetime]::MinValue; if ([datetime]::TryParseExact($env:DNL_NOW, 'yyyy-MM-dd HH:mm', $script:Inv, 'None', [ref]$d)) { return $d } }
    return (Get-Date)
}

function ConvertTo-Clock([string]$Text) {
    <# '7', '7:30', '07.30', '1930' -> a TimeSpan, or $null if it isn't a time of day. #>
    $t = "$Text".Trim() -replace '[.]', ':'
    if ($t -match '^(\d{1,2})$') { $t = "$($Matches[1]):00" }
    elseif ($t -match '^(\d{1,2})(\d{2})$') { $t = "$($Matches[1]):$($Matches[2])" }
    if ($t -notmatch '^(\d{1,2}):(\d{2})$') { return $null }
    $h = [int]$Matches[1]; $m = [int]$Matches[2]
    if ($h -gt 23 -or $m -gt 59) { return $null }
    return (New-Object TimeSpan $h, $m, 0)
}
function Format-Clock($Time) { if ($Time -is [datetime]) { return $Time.ToString('HH:mm') }; return ('{0:00}:{1:00}' -f $Time.Hours, $Time.Minutes) }

function Get-Number([string]$Text) {
    $v = 0.0
    if ([double]::TryParse("$Text".Trim(), [Globalization.NumberStyles]::Float, $script:Inv, [ref]$v)) { return $v }
    return $null
}

function Get-SunPlace {
    <# The latitude and longitude to use: from the place picked, or typed in. $null if neither. #>
    $lat = $null; $lon = $null
    if ($script:Settings.Place -and $script:Places.Contains($script:Settings.Place)) {
        $p = $script:Places[$script:Settings.Place] -split ','
        $lat = [double]::Parse($p[0], $script:Inv); $lon = [double]::Parse($p[1], $script:Inv)
    } else { $lat = Get-Number $script:Settings.Lat; $lon = Get-Number $script:Settings.Lon }
    if ($null -eq $lat -or $null -eq $lon -or [Math]::Abs($lat) -gt 90 -or [Math]::Abs($lon) -gt 180) { return $null }
    return @{ Lat = $lat; Lon = $lon }
}

function Get-SunTimes([datetime]$Date, [double]$Lat, [double]$Lon) {
    <# Sunrise and sunset in local time on a date (the NOAA sunrise equation, good to a minute or two).
       Kind: Normal, AlwaysUp (midnight sun) or AlwaysDown (polar night). #>
    $rad = [Math]::PI / 180
    $n = $Date.DayOfYear
    $lngHour = $Lon / 15
    $calc = {
        param([bool]$Rise)
        $t = $n + (($(if ($Rise) { 6 } else { 18 }) - $lngHour) / 24)
        $m = (0.9856 * $t) - 3.289
        $l = $m + (1.916 * [Math]::Sin($m * $rad)) + (0.020 * [Math]::Sin(2 * $m * $rad)) + 282.634
        $l = (($l % 360) + 360) % 360
        $ra = [Math]::Atan(0.91764 * [Math]::Tan($l * $rad)) / $rad
        $ra = (($ra % 360) + 360) % 360
        $ra = ($ra + ([Math]::Floor($l / 90) * 90 - [Math]::Floor($ra / 90) * 90)) / 15
        $sinDec = 0.39782 * [Math]::Sin($l * $rad)
        $cosDec = [Math]::Cos([Math]::Asin($sinDec))
        $cosH = ([Math]::Cos(90.833 * $rad) - ($sinDec * [Math]::Sin($Lat * $rad))) / ($cosDec * [Math]::Cos($Lat * $rad))
        if ($cosH -gt 1) { return 'AlwaysDown' }
        if ($cosH -lt -1) { return 'AlwaysUp' }
        $h = if ($Rise) { 360 - ([Math]::Acos($cosH) / $rad) } else { [Math]::Acos($cosH) / $rad }
        $h = $h / 15
        $ut = $h + $ra - (0.06571 * $t) - 6.622 - $lngHour
        $ut = (($ut % 24) + 24) % 24
        $utc = (New-Object datetime $Date.Year, $Date.Month, $Date.Day, 0, 0, 0, ([DateTimeKind]::Utc)).AddHours($ut)
        $local = $utc.ToLocalTime()
        # The UTC hour can fall on the day before or after; keep it on the date asked about.
        $local = $Date.Date.Add($local.TimeOfDay)
        return $local
    }
    $rise = & $calc $true; $set = & $calc $false
    if ($rise -is [string]) { return @{ Kind = $rise } }
    if ($set -is [string]) { return @{ Kind = $set } }
    return @{ Kind = 'Normal'; Rise = $rise; Set = $set }
}

function Get-Schedule {
    <# What's due at a moment: Phase (Day or Night), Next (when it next changes), NextPhase, Why (words for
       the next change), and today's sunrise and sunset in Sun mode. Problem says why it can't be worked out. #>
    param([datetime]$At = (Get-Now))
    $r = @{ Phase = 'Day'; Next = $null; NextPhase = ''; Why = ''; Rise = $null; Set = $null; SunKind = ''; Problem = '' }
    $events = New-Object System.Collections.ArrayList
    if ($script:Settings.Mode -eq 'Sun') {
        $loc = Get-SunPlace
        if (-not $loc) { $r.Problem = 'Pick a place, or type a latitude and longitude, for sunrise and sunset.'; return $r }
        $ro = [int](Get-Number $script:Settings.RiseOffset); $so = [int](Get-Number $script:Settings.SetOffset)
        foreach ($d in -1..2) {
            $day = $At.Date.AddDays($d)
            $s = Get-SunTimes $day $loc.Lat $loc.Lon
            if ($d -eq 0) { $r.SunKind = $s.Kind; $r.Rise = $s.Rise; $r.Set = $s.Set }
            switch ($s.Kind) {
                'Normal' {
                    [void]$events.Add(@{ At = $s.Rise.AddMinutes($ro); Phase = 'Day'; Why = $(if ($ro) { "$(Format-Clock $s.Rise.AddMinutes($ro)), $([Math]::Abs($ro)) minutes $(if ($ro -gt 0) { 'after' } else { 'before' }) sunrise" } else { "$(Format-Clock $s.Rise) (sunrise)" }) })
                    [void]$events.Add(@{ At = $s.Set.AddMinutes($so); Phase = 'Night'; Why = $(if ($so) { "$(Format-Clock $s.Set.AddMinutes($so)), $([Math]::Abs($so)) minutes $(if ($so -gt 0) { 'after' } else { 'before' }) sunset" } else { "$(Format-Clock $s.Set) (sunset)" }) })
                }
                'AlwaysUp' { [void]$events.Add(@{ At = $day; Phase = 'Day'; Why = 'midnight (the sun doesn''t set today)' }) }
                'AlwaysDown' { [void]$events.Add(@{ At = $day; Phase = 'Night'; Why = 'midnight (the sun doesn''t rise today)' }) }
            }
        }
    } else {
        $da = ConvertTo-Clock $script:Settings.DayAt; $na = ConvertTo-Clock $script:Settings.NightAt
        if (-not $da -or -not $na) { $r.Problem = 'Type the times like 07:00 and 19:30.'; return $r }
        if ($da -eq $na) { $r.Problem = 'The day and night looks can''t start at the same time.'; return $r }
        foreach ($d in -1..2) {
            $day = $At.Date.AddDays($d)
            [void]$events.Add(@{ At = $day.Add($da); Phase = 'Day'; Why = Format-Clock $da })
            [void]$events.Add(@{ At = $day.Add($na); Phase = 'Night'; Why = Format-Clock $na })
        }
    }
    $sorted = @($events | Sort-Object { $_.At })
    $last = @($sorted | Where-Object { $_.At -le $At } | Select-Object -Last 1)[0]
    $next = @($sorted | Where-Object { $_.At -gt $At -and (-not $last -or $_.Phase -ne $last.Phase) } | Select-Object -First 1)[0]
    if ($last) { $r.Phase = $last.Phase }
    if ($next) { $r.Next = $next.At; $r.NextPhase = $next.Phase; $r.Why = $next.Why }
    return $r
}

function Get-Wanted {
    <# The look that should be on now: the schedule's, unless Day look now / Night look now holds one until the next switch. #>
    $now = Get-Now
    $s = Get-Schedule $now
    $s.Held = $false
    $until = [datetime]::MinValue
    if ($script:Settings.HoldPhase -and [datetime]::TryParseExact($script:Settings.HoldUntil, 'yyyy-MM-dd HH:mm', $script:Inv, 'None', [ref]$until)) {
        if ($now -lt $until) { $s.Phase = $script:Settings.HoldPhase; $s.Held = $true; $s.HoldUntil = $until }
        else { $script:Settings.HoldPhase = ''; $script:Settings.HoldUntil = '' }
    }
    return $s
}

# ---------------------------------------------------------------------------
#  Putting a look on: light/dark in the registry, the wallpaper, a theme file
#  (DNL_TEST_REG: write light/dark there instead; DNL_NO_DESKTOP: leave the wallpaper,
#   theme and the "settings changed" message alone - both for tests)
# ---------------------------------------------------------------------------
$script:PersonalizeKey = if ($env:DNL_TEST_REG) { $env:DNL_TEST_REG } else { 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' }

if (-not ('DnlNative' -as [type])) {
    Add-Type -Namespace '' -Name 'DnlNative' -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool SystemParametersInfo(int action, int param, string value, int winIni);
[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern System.IntPtr SendMessageTimeout(System.IntPtr hWnd, int msg, System.IntPtr wParam, string lParam, int flags, int timeout, out System.IntPtr result);
'@
}

function Get-WindowsLook {
    <# What Windows is using now: @{ Apps = 'Light'|'Dark'; System = 'Light'|'Dark' }. #>
    $r = @{ Apps = 'Light'; System = 'Light' }
    try {
        $k = Get-ItemProperty -Path $script:PersonalizeKey -ErrorAction Stop
        if ($null -ne $k.AppsUseLightTheme -and [int]$k.AppsUseLightTheme -eq 0) { $r.Apps = 'Dark' }
        if ($null -ne $k.SystemUsesLightTheme -and [int]$k.SystemUsesLightTheme -eq 0) { $r.System = 'Dark' }
    } catch { Write-Verbose 'No Personalize key yet' }
    return $r
}

function Get-CurrentWallpaper {
    try { return [string](Get-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallPaper -ErrorAction Stop).WallPaper } catch { return '' }   # no wallpaper set
}

function Send-LookChanged {
    <# Tells open windows the colours changed, so the taskbar and apps follow straight away. #>
    if ($env:DNL_NO_DESKTOP) { return }
    $res = [IntPtr]::Zero
    [void][DnlNative]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [IntPtr]::Zero, 'ImmersiveColorSet', 2, 3000, [ref]$res)
}

function Use-ThemeFile([string]$Path) {
    <# Applies a .theme file. Windows opens Settings to do it, so Settings is closed again afterwards. #>
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return "The theme file isn't there any more: $Path" }
    if ($env:DNL_NO_DESKTOP) { Write-AppLog "Test: would apply theme $Path"; return '' }
    $before = @(Get-Process SystemSettings -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    Start-Process -FilePath $Path
    for ($n = 0; $n -lt 30; $n++) {
        Start-Sleep -Milliseconds 250
        $p = @(Get-Process SystemSettings -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id -and $_.MainWindowHandle -ne 0 })
        if ($p.Count) { Start-Sleep -Milliseconds 1200; foreach ($x in $p) { [void]$x.CloseMainWindow() }; break }
    }
    return ''
}

function Use-Wallpaper([string]$Path) {
    if (-not $Path) { return '' }
    if (-not (Test-Path -LiteralPath $Path)) { return "The wallpaper picture isn't there any more: $Path" }
    if ($env:DNL_NO_DESKTOP) { Write-AppLog "Test: would set the wallpaper to $Path"; return '' }
    if ((Get-CurrentWallpaper) -eq $Path) { return '' }
    if (-not [DnlNative]::SystemParametersInfo(20, 0, $Path, 3)) { return "Windows wouldn't use $Path as the wallpaper." }
    return ''
}

function Add-SwitchLog([string]$Text) {
    try { Add-Content -LiteralPath $script:HistoryPath -Value ('{0}  {1}' -f (Get-Now).ToString('yyyy-MM-dd HH:mm'), $Text) -Encoding UTF8 } catch { Write-Verbose 'no history' }
}

function Set-Look {
    <# Puts the Day or Night look on. A theme file is applied only when the look changes (or -Force),
       because it opens Settings for a moment. Returns problems as text ('' when all went well). #>
    param([ValidateSet('Day', 'Night')][string]$Phase, [switch]$Force, [string]$Why = '')
    $s = $script:Settings
    $changed = $Force -or $s.LastPhase -ne $Phase
    $problems = New-Object System.Collections.ArrayList
    if ($changed -and $s["$($Phase)Theme"]) { $p = Use-ThemeFile $s["$($Phase)Theme"]; if ($p) { [void]$problems.Add($p) } }
    if (-not (Test-Path -LiteralPath $script:PersonalizeKey)) { New-Item -Path $script:PersonalizeKey -Force | Out-Null }
    foreach ($pair in @(@('Apps', 'AppsUseLightTheme'), @('System', 'SystemUsesLightTheme'))) {
        $want = $s["$Phase$($pair[0])"]
        if ($want -eq 'Light' -or $want -eq 'Dark') {
            Set-ItemProperty -Path $script:PersonalizeKey -Name $pair[1] -Value $(if ($want -eq 'Light') { 1 } else { 0 }) -Type DWord
        }
    }
    $p = Use-Wallpaper $s["$($Phase)Wallpaper"]; if ($p) { [void]$problems.Add($p) }
    Send-LookChanged
    if ($s.LastPhase -ne $Phase -or $Why -eq 'by hand') { Add-SwitchLog "$Phase look on$(if ($Why) { " ($Why)" })" }
    $s.LastPhase = $Phase
    Save-AppSetting
    foreach ($p in $problems) { Write-AppLog $p }
    return ($problems -join ' ')
}

# ---------------------------------------------------------------------------
#  The scheduled task: runs this script with -Apply at the next switch and at sign-in
# ---------------------------------------------------------------------------
function Get-TaskCommand {
    <# conhost --headless runs PowerShell without even a flash of a console window (Windows 10 1809 and later). #>
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $args1 = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Apply"
    $con = Join-Path $env:SystemRoot 'System32\conhost.exe'
    if (Test-Path -LiteralPath $con) { return @{ Exe = $con; Args = "--headless `"$ps`" $args1" } }
    return @{ Exe = $ps; Args = "-WindowStyle Hidden $args1" }
}

function Get-SwitchTask { return (Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue | Select-Object -First 1) }

function Update-SwitchTask {
    <# Makes or updates the task: at sign-in, and once at the next switch (StartWhenAvailable catches up
       after sleep or a switched-off PC). Returns '' or what went wrong. #>
    param($Next)
    try {
        $cmd = Get-TaskCommand
        $user = "$env:USERDOMAIN\$env:USERNAME"
        $action = New-ScheduledTaskAction -Execute $cmd.Exe -Argument $cmd.Args
        $triggers = @(New-ScheduledTaskTrigger -AtLogOn -User $user)
        if ($Next) { $triggers += New-ScheduledTaskTrigger -Once -At ([datetime]$Next).AddSeconds(5) }
        $set = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew
        $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
        $task = New-ScheduledTask -Action $action -Trigger $triggers -Settings $set -Principal $principal -Description "Switches between the day and night looks ($script:AppName). Turn it off in the app."
        Register-ScheduledTask -TaskName $script:TaskName -InputObject $task -Force | Out-Null
        return ''
    } catch { Write-AppLog "Task couldn't be set: $($_.Exception.Message)"; return "The switching task couldn't be set: $($_.Exception.Message)" }
}

function Remove-SwitchTask {
    try { if (Get-SwitchTask) { Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false }; return '' }
    catch { Write-AppLog "Task couldn't be removed: $($_.Exception.Message)"; return "The switching task couldn't be removed: $($_.Exception.Message)" }
}

function Invoke-Switch {
    <# Puts on the look that's due now and sets the task for the next switch. Used by -Apply and the window. #>
    param([switch]$Force)
    $w = Get-Wanted
    if ($w.Problem) { return @{ Problem = $w.Problem; Wanted = $w } }
    $why = if ($w.Held) { 'kept on by hand' } else { 'on time' }
    $p = Set-Look $w.Phase -Force:$Force -Why $why
    if ($script:Settings.Auto -eq 'True') {
        $next = if ($w.Held) { $w.HoldUntil } else { $w.Next }
        $t = Update-SwitchTask $next
        if ($t) { $p = "$p $t".Trim() }
    }
    return @{ Problem = $p; Wanted = $w }
}

if ($Apply) {
    # No window: the scheduled task's run.
    try {
        $r = Invoke-Switch
        Write-AppLog "Apply: $($r.Wanted.Phase) look$(if ($r.Wanted.Next) { ", next switch $($r.Wanted.Next.ToString('yyyy-MM-dd HH:mm'))" })$(if ($r.Problem) { ". $($r.Problem)" })"
    } catch { Write-AppLog "Apply error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
    return
}
#endregion ENGINE

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

# ---------------------------------------------------------------------------
#  Look of this app: Light, Dark or System (follow Windows), used from the next start.
#  The colour is fixed: it's chosen when the app is built, not in Settings.
#  (DNL_PREVIEW_ACCENT is only for making colour previews.)
# ---------------------------------------------------------------------------
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }   # no Windows look setting to read: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:AccentColour = '#2E7D4F'   # Forest, picked by Jason 2026-12-14
if ($env:DNL_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:DNL_PREVIEW_ACCENT }
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Sun = '#F2B33D'; Moon = '#AFC3FF' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#858B97'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Sun = '#D98E04'; Moon = '#3D4F8F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('DnlDwm' -as [type])) { Add-Type -Namespace '' -Name 'DnlDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][DnlDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Day-And-Night-Look-Switcher.ico'

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, round choice buttons, drop-down lists, list rows, menus and the calendar.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Accent}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="MiniList" TargetType="ListBox">
      <Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="Background" Value="{Field}"/><Setter Property="Padding" Value="3"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
        </Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Day-And-Night-Look-Switcher.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and the switch log: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Day and Night Look Switcher changes how Windows looks at the times you choose: light by day and dark by night, a different wallpaper for each, and a Windows theme too if you want one. It can follow the clock, or sunrise and sunset where you live (worked out on this PC; nothing is looked up on the internet).
## The day look and the night look
Each look has four parts:
- Apps: whether apps such as File Explorer and Settings are light or dark.
- Windows: whether the taskbar and Start are light or dark. Leave as it is keeps whatever you have for that part.
- Wallpaper: Choose picture... picks the desktop picture for that look; No change leaves the wallpaper alone.
- Theme file: a Windows theme (.theme) to apply as well, such as one you saved in Settings > Personalisation > Themes. Choose theme... picks the .theme file for that look. Windows opens Settings for a moment to apply a theme, and the app closes it again; that only happens when the look changes, not every time it checks. Most people don't need one.
Put it on now puts that look on straight away, to try it.

=== When
## Set times
The day look comes on at one time and the night look at another, every day (such as 07:00 and 19:00).
## Sunrise and sunset
- Pick the nearest place on the list, or Somewhere else and type its latitude and longitude (such as 53.48 and -2.24; west and south are minus).
- The minutes move the switch: 30 after sunset means half an hour after the sun goes down; -30 means half an hour before.
- Today's sunrise and sunset are shown underneath.
## Switching automatically
Tick Switch automatically and the app makes a task in Windows Task Scheduler. It runs at each switch time and when you sign in, so the looks change even when this app is closed, and it catches up after the PC has been asleep or off. Untick it to take the task away. Nothing else is installed.
The task runs the copy of the app it was made from. Opening a newer version of the app points the task at that version.
## Day look now and night look now
- Day look now and Night look now put that look on until the next switch; then the timetable carries on as usual.
- Back to the timetable puts on the look that's due now.

=== More
## The switch log
Recent switches lists when each look came on, and whether by the timetable or by hand.
## Settings
Settings has this app's own look (Light, Dark or the same as Windows; used from the next start). Everything else is on the main window and is saved as you change it.
## Where your settings are kept
%APPDATA%\Day and Night Look Switcher holds settings.json, switches.log and the app's log. About shows the full path. Nothing is sent anywhere.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="520" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="This app's look" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,4,0,0"/>
    </StackPanel>
    <TextBlock Text="The look is used the next time the app starts. The day and night looks for Windows are set on the main window." Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-Settings {
    <# Settings: stays open after Save (house rule); Close shuts it. #>
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = 'Settings'
    $f = @{}
    foreach ($n in 'StLight', 'StDark', 'StSystem', 'StMessage', 'BtnSave', 'BtnClose') { $f[$n] = $w.FindName($n) }
    switch ($script:Settings.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'System' { $f.StSystem.IsChecked = $true } default { $f.StLight.IsChecked = $true } }
    foreach ($b in $f.StLight, $f.StDark, $f.StSystem) { $b.Add_Click({ $f.StMessage.Text = '' }) }
    $f.BtnClose.Add_Click({ $w.Close() })
    $f.BtnSave.Add_Click({
            $script:Settings.Look = if ($f.StDark.IsChecked) { 'Dark' } elseif ($f.StSystem.IsChecked) { 'System' } else { 'Light' }
            Save-AppSetting
            $f.StMessage.Foreground = Get-Brush 'Good'
            $f.StMessage.Text = if ($script:Settings.Look -ne $script:StartLook) { 'Saved. The new look is used the next time the app starts.' } else { 'Saved.' }
        })
    [void]$w.ShowDialog()
}

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
function Get-LookCardXaml([string]$P, [string]$Name, [string]$Glyph, [string]$Tone) {
    <# One look's card (Day or Night): apps, Windows, wallpaper and theme. #>
    return @"
        <Border Style="{StaticResource Card}" Padding="18,14">
          <StackPanel>
            <DockPanel>
              <Button x:Name="Btn$($P)Try" DockPanel.Dock="Right" Content="Put it on now" Style="{StaticResource Small}" Margin="0" ToolTip="Put the $($Name.ToLowerInvariant()) on straight away, until the next switch"/>
              <TextBlock Text="$Glyph" FontFamily="Segoe MDL2 Assets" FontSize="20" Foreground="{$Tone}" VerticalAlignment="Center" Margin="0,0,10,0"/>
              <TextBlock Text="$Name" FontSize="17" FontWeight="SemiBold" VerticalAlignment="Center"/>
            </DockPanel>
            <TextBlock Text="Apps" Style="{StaticResource Label}" Margin="0,12,0,2"/>
            <StackPanel Orientation="Horizontal">
              <RadioButton x:Name="$($P)AppsLight" Content="Light" GroupName="$($P)Apps" Margin="0,4,18,0"/>
              <RadioButton x:Name="$($P)AppsDark" Content="Dark" GroupName="$($P)Apps" Margin="0,4,18,0"/>
              <RadioButton x:Name="$($P)AppsLeave" Content="Leave as it is" GroupName="$($P)Apps" Margin="0,4,0,0"/>
            </StackPanel>
            <TextBlock Text="Windows (the taskbar and Start)" Style="{StaticResource Label}" Margin="0,12,0,2"/>
            <StackPanel Orientation="Horizontal">
              <RadioButton x:Name="$($P)SystemLight" Content="Light" GroupName="$($P)System" Margin="0,4,18,0"/>
              <RadioButton x:Name="$($P)SystemDark" Content="Dark" GroupName="$($P)System" Margin="0,4,18,0"/>
              <RadioButton x:Name="$($P)SystemLeave" Content="Leave as it is" GroupName="$($P)System" Margin="0,4,0,0"/>
            </StackPanel>
            <TextBlock Text="Wallpaper" Style="{StaticResource Label}" Margin="0,14,0,6"/>
            <DockPanel>
              <Border DockPanel.Dock="Left" Width="176" Height="99" CornerRadius="6" Background="{Band}" BorderBrush="{Line}" BorderThickness="1" ClipToBounds="True" Margin="0,0,12,0">
                <Grid>
                  <TextBlock x:Name="$($P)WallNone" Text="No change" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  <Image x:Name="$($P)WallImage" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
                </Grid>
              </Border>
              <StackPanel VerticalAlignment="Top">
                <Button x:Name="Btn$($P)Wall" Content="Choose picture..." Style="{StaticResource Small}" HorizontalAlignment="Left" Margin="0,0,0,6"/>
                <Button x:Name="Btn$($P)NoWall" Content="No change" Style="{StaticResource Small}" HorizontalAlignment="Left" Margin="0,0,0,6" ToolTip="Leave the wallpaper as it is"/>
                <TextBlock x:Name="$($P)WallName" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="34"/>
              </StackPanel>
            </DockPanel>
            <TextBlock Text="Theme file (optional)" Style="{StaticResource Label}" Margin="0,14,0,6"/>
            <DockPanel>
              <Button x:Name="Btn$($P)NoTheme" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="No theme file for this look"/>
              <Button x:Name="Btn$($P)Theme" DockPanel.Dock="Right" Content="Choose theme..." Style="{StaticResource Small}" Margin="0" ToolTip="A Windows theme (.theme) to apply too: Settings opens for a moment to do it"/>
              <TextBlock x:Name="$($P)ThemeName" Foreground="{Soft}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,10,0"/>
            </DockPanel>
          </StackPanel>
        </Border>
"@
}

$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1180" Height="860" MinWidth="980" MinHeight="620" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <StackPanel Orientation="Horizontal">
        <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Day and Night Look Switcher" FontSize="20" FontWeight="SemiBold"/>
          <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
        </StackPanel>
      </StackPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="16,14,16,14">
        <!-- Now -->
        <Border CornerRadius="10" Background="{Band}" Padding="20,16">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" VerticalAlignment="Center">
              <WrapPanel HorizontalAlignment="Right">
                <Button x:Name="BtnDayNow" Margin="0,0,8,0" ToolTip="Put the day look on until the next switch">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE706;" FontFamily="Segoe MDL2 Assets" Foreground="{Sun}" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Day look now"/></StackPanel>
                </Button>
                <Button x:Name="BtnNightNow" Margin="0" ToolTip="Put the night look on until the next switch">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE708;" FontFamily="Segoe MDL2 Assets" Foreground="{Moon}" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Night look now"/></StackPanel>
                </Button>
              </WrapPanel>
              <Button x:Name="BtnBack" Content="Back to the timetable" Style="{StaticResource Small}" HorizontalAlignment="Right" Margin="0,8,0,0" ToolTip="Put on the look that's due now"/>
            </StackPanel>
            <TextBlock x:Name="TxtGlyph" DockPanel.Dock="Left" FontFamily="Segoe MDL2 Assets" FontSize="44" VerticalAlignment="Center" Margin="0,0,18,0"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="TxtPhase" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
              <TextBlock x:Name="TxtNext" TextWrapping="Wrap" Margin="0,3,0,0"/>
              <TextBlock x:Name="TxtWindows" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,5,0,0"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <!-- The two looks -->
        <Grid Margin="0,14,0,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
DAYCARD
          <Grid Grid.Column="2">
NIGHTCARD
          </Grid>
        </Grid>
        <!-- When, and the switch log -->
        <Grid Margin="0,14,0,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Style="{StaticResource Card}" Padding="18,14">
            <StackPanel>
              <TextBlock Text="When" FontSize="17" FontWeight="SemiBold"/>
              <RadioButton x:Name="ModeTimes" Content="Set times" GroupName="Mode" Margin="0,12,0,0"/>
              <StackPanel x:Name="TimesPanel" Orientation="Horizontal" Margin="28,8,0,0">
                <TextBlock Text="Day look from" VerticalAlignment="Center" Margin="0,0,8,0"/>
                <TextBox x:Name="TxtDayAt" Style="{StaticResource ClearBox}" Width="112" ToolTip="Such as 07:00"/>
                <TextBlock Text="Night look from" VerticalAlignment="Center" Margin="18,0,8,0"/>
                <TextBox x:Name="TxtNightAt" Style="{StaticResource ClearBox}" Width="112" ToolTip="Such as 19:30"/>
              </StackPanel>
              <RadioButton x:Name="ModeSun" Content="Sunrise and sunset" GroupName="Mode" Margin="0,14,0,0"/>
              <StackPanel x:Name="SunPanel" Margin="28,8,0,0">
                <DockPanel>
                  <TextBlock Text="Place" VerticalAlignment="Center" Width="74"/>
                  <ComboBox x:Name="CmbPlace" Margin="0" Width="250" HorizontalAlignment="Left"/>
                </DockPanel>
                <StackPanel x:Name="LatLonPanel" Orientation="Horizontal" Margin="0,8,0,0">
                  <TextBlock Text="Latitude" VerticalAlignment="Center" Width="74"/>
                  <TextBox x:Name="TxtLat" Style="{StaticResource ClearBox}" Width="110" ToolTip="Such as 53.48 (south is minus)"/>
                  <TextBlock Text="Longitude" VerticalAlignment="Center" Margin="16,0,8,0"/>
                  <TextBox x:Name="TxtLon" Style="{StaticResource ClearBox}" Width="110" ToolTip="Such as -2.24 (west is minus)"/>
                </StackPanel>
                <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
                  <TextBlock Text="Day look" VerticalAlignment="Center" Width="74"/>
                  <TextBox x:Name="TxtRiseOff" Style="{StaticResource ClearBox}" Width="104" ToolTip="Minutes: 30 is half an hour after sunrise, -30 half an hour before"/>
                  <TextBlock Text="minutes after sunrise" VerticalAlignment="Center" Margin="8,0,0,0"/>
                </StackPanel>
                <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
                  <TextBlock Text="Night look" VerticalAlignment="Center" Width="74"/>
                  <TextBox x:Name="TxtSetOff" Style="{StaticResource ClearBox}" Width="104" ToolTip="Minutes: 30 is half an hour after sunset, -30 half an hour before"/>
                  <TextBlock Text="minutes after sunset" VerticalAlignment="Center" Margin="8,0,0,0"/>
                </StackPanel>
                <TextBlock x:Name="TxtSunToday" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,10,0,0"/>
              </StackPanel>
              <Border Height="1" Background="{Line}" Margin="0,16,0,12"/>
              <CheckBox x:Name="ChkAuto" Content="Switch automatically, even when this app is closed" Margin="0"/>
              <TextBlock x:Name="TxtTask" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="28,6,0,0"/>
            </StackPanel>
          </Border>
          <Border Grid.Column="2" Style="{StaticResource Card}" Padding="18,14">
            <DockPanel>
              <TextBlock DockPanel.Dock="Top" Text="Recent switches" FontSize="17" FontWeight="SemiBold"/>
              <TextBlock x:Name="TxtNoHistory" DockPanel.Dock="Top" Text="No switches yet." Foreground="{Soft}" Margin="0,10,0,0"/>
              <ListBox x:Name="LstHistory" Style="{StaticResource MiniList}" Margin="0,10,0,0" MinHeight="150" MaxHeight="300"/>
            </DockPanel>
          </Border>
        </Grid>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@
$mainXaml = $mainXaml.Replace('DAYCARD', (Get-LookCardXaml 'Day' 'Day look' '&#xE706;' 'Sun')).Replace('NIGHTCARD', (Get-LookCardXaml 'Night' 'Night look' '&#xE708;' 'Moon'))

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Get-Thumbnail([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $bi = New-Object Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.DecodePixelWidth = 360
        $bi.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($Path)); $bi.EndInit(); $bi.Freeze()
        return $bi
    } catch { return $null }   # a picture that can't be read: no preview
}

function Format-When([datetime]$At) {
    <# '16:02 today', '07:00 tomorrow', '07:00 on Friday'. #>
    $d = ($At.Date - (Get-Now).Date).Days
    $day = if ($d -eq 0) { 'today' } elseif ($d -eq 1) { 'tomorrow' } else { "on $($At.ToString('dddd d MMMM', $script:UK))" }
    return "$(Format-Clock $At) $day"
}

function Show-Form {
    <# Fills the controls from the settings (no saving while it does). #>
    $ui = $script:UI; $s = $script:Settings
    $script:Filling = $true
    foreach ($p in 'Day', 'Night') {
        foreach ($part in 'Apps', 'System') { $v = $s["$p$part"]; if ($v -notin 'Light', 'Dark', 'Leave') { $v = 'Leave' }; $ui["$p$part$v"].IsChecked = $true }
        $wall = $s["$($p)Wallpaper"]
        $ui["$($p)WallImage"].Source = Get-Thumbnail $wall
        $ui["$($p)WallNone"].Text = if ($wall -and -not (Test-Path -LiteralPath $wall)) { 'Picture missing' } else { 'No change' }
        $ui["$($p)WallName"].Text = if ($wall) { Split-Path -Leaf $wall } else { 'The wallpaper is left as it is.' }
        $ui["Btn$($p)NoWall"].Visibility = if ($wall) { 'Visible' } else { 'Collapsed' }
        $th = $s["$($p)Theme"]
        $ui["$($p)ThemeName"].Text = if ($th) { [IO.Path]::GetFileNameWithoutExtension($th) } else { 'None' }
        $ui["Btn$($p)NoTheme"].Visibility = if ($th) { 'Visible' } else { 'Collapsed' }
    }
    $ui.ModeTimes.IsChecked = ($s.Mode -ne 'Sun'); $ui.ModeSun.IsChecked = ($s.Mode -eq 'Sun')
    if ($ui.TxtDayAt.Text -ne $s.DayAt) { $ui.TxtDayAt.Text = $s.DayAt }
    if ($ui.TxtNightAt.Text -ne $s.NightAt) { $ui.TxtNightAt.Text = $s.NightAt }
    $ui.CmbPlace.SelectedItem = if ($s.Place -and $script:Places.Contains($s.Place)) { $s.Place } elseif ($s.Lat -or $s.Lon) { 'Somewhere else' } else { 'Pick a place' }
    if ($ui.TxtLat.Text -ne $s.Lat) { $ui.TxtLat.Text = $s.Lat }
    if ($ui.TxtLon.Text -ne $s.Lon) { $ui.TxtLon.Text = $s.Lon }
    if ($ui.TxtRiseOff.Text -ne $s.RiseOffset) { $ui.TxtRiseOff.Text = $s.RiseOffset }
    if ($ui.TxtSetOff.Text -ne $s.SetOffset) { $ui.TxtSetOff.Text = $s.SetOffset }
    $ui.ChkAuto.IsChecked = ($s.Auto -eq 'True')
    $script:Filling = $false
    Update-ModePanels
}

function Update-ModePanels {
    $ui = $script:UI
    $sun = [bool]$ui.ModeSun.IsChecked
    $ui.TimesPanel.IsEnabled = -not $sun; $ui.SunPanel.IsEnabled = $sun
    $ui.TimesPanel.Opacity = if ($sun) { 0.5 } else { 1 }; $ui.SunPanel.Opacity = if ($sun) { 1 } else { 0.5 }
    $ui.LatLonPanel.Visibility = if ([string]$ui.CmbPlace.SelectedItem -eq 'Somewhere else') { 'Visible' } else { 'Collapsed' }
}

function Show-Now {
    <# The top card, the summary, today's sun times, the task line and the switch log. #>
    $ui = $script:UI; $s = $script:Settings
    $w = Get-Wanted
    $win = Get-WindowsLook
    $ui.TxtWindows.Text = "Windows now: apps $($win.Apps.ToLowerInvariant()), the taskbar and Start $($win.System.ToLowerInvariant())."
    if ($w.Problem) {
        $ui.TxtGlyph.Text = [string][char]0xE7BA; $ui.TxtGlyph.Foreground = Get-Brush 'Warn'
        $ui.TxtPhase.Text = 'Not set up yet'; $ui.TxtNext.Text = $w.Problem
        $ui.TxtSummary.Text = 'Set when the looks change, below.'
    } else {
        $day = $w.Phase -eq 'Day'
        $ui.TxtGlyph.Text = if ($day) { [string][char]0xE706 } else { [string][char]0xE708 }
        $ui.TxtGlyph.Foreground = Get-Brush $(if ($day) { 'Sun' } else { 'Moon' })
        $on = if ($s.LastPhase -eq $w.Phase) { 'is on' } else { 'is due' }
        $ui.TxtPhase.Text = if ($w.Held) { "The $($w.Phase.ToLowerInvariant()) look is on, kept on by hand" } else { "$(if ($day) { 'Daytime' } else { 'Night-time' }): the $($w.Phase.ToLowerInvariant()) look $on" }
        $extra = ''
        $open = $w.Why.IndexOf([char]40); $comma = $w.Why.IndexOf([char]44)
        if ($open -ge 0) { $extra = ' ' + $w.Why.Substring($open) } elseif ($comma -ge 0) { $extra = ' (' + $w.Why.Substring($comma + 2) + ')' }
        $ui.TxtNext.Text = if ($w.Held) { "Until the timetable's next switch, at $(Format-When $w.HoldUntil)." }
            elseif ($w.Next) { "The $($w.NextPhase.ToLowerInvariant()) look comes on at $(Format-When $w.Next)$extra." }
            else { 'No switch in the next two days.' }
        $ui.TxtSummary.Text = if ($s.Auto -eq 'True') { "Switching automatically$(if ($w.Next -and -not $w.Held) { ": $($w.NextPhase.ToLowerInvariant()) look at $(Format-When $w.Next)" })" } else { 'Automatic switching is off: tick Switch automatically to turn it on.' }
    }
    $ui.BtnBack.Visibility = if ($w.Held) { 'Visible' } else { 'Collapsed' }
    # Sun times
    if ($s.Mode -eq 'Sun') {
        $sch = Get-Schedule
        $ui.TxtSunToday.Text = if (-not (Get-SunPlace)) { 'Pick a place, or Somewhere else and type its latitude and longitude.' }
            elseif ($sch.SunKind -eq 'AlwaysUp') { "Today the sun doesn't set there: the day look stays on." }
            elseif ($sch.SunKind -eq 'AlwaysDown') { "Today the sun doesn't rise there: the night look stays on." }
            else { "Today: sunrise $(Format-Clock $sch.Rise), sunset $(Format-Clock $sch.Set)." }
    } else { $ui.TxtSunToday.Text = '' }
    # The task
    if ($s.Auto -eq 'True') {
        $t = Get-SwitchTask
        if (-not $t) { $ui.TxtTask.Text = 'The task is missing: untick and tick again to make it.'; $ui.TxtTask.Foreground = Get-Brush 'Warn' }
        else {
            $info = $t | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue
            $next = if ($info -and $info.NextRunTime) { "; next run $(Format-When $info.NextRunTime)" } else { '' }
            $ui.TxtTask.Text = "A task in Task Scheduler ($script:TaskName) switches at each change and when you sign in$next."
            $ui.TxtTask.Foreground = Get-Brush 'Soft'
        }
    } else { $ui.TxtTask.Text = 'Off: the looks only change when you press the buttons above.'; $ui.TxtTask.Foreground = Get-Brush 'Soft' }
    # Switch log, newest first
    $lines = @()
    if (Test-Path -LiteralPath $script:HistoryPath) { $lines = @(Get-Content -LiteralPath $script:HistoryPath -Encoding UTF8 -Tail 12) }
    [array]::Reverse($lines)
    $ui.LstHistory.ItemsSource = @($lines | ForEach-Object {
            $d = [datetime]::MinValue
            if ($_ -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2})  (.*)$' -and [datetime]::TryParseExact($Matches[1], 'yyyy-MM-dd HH:mm', $script:Inv, 'None', [ref]$d)) { "$($d.ToString('ddd d MMM  HH:mm', $script:UK))    $($Matches[2])" } else { $_ } })
    $ui.LstHistory.Visibility = if ($lines.Count) { 'Visible' } else { 'Collapsed' }
    $ui.TxtNoHistory.Visibility = if ($lines.Count) { 'Collapsed' } else { 'Visible' }
}

function Save-Form {
    <# Reads the controls into the settings and saves them. Returns '' or what's wrong (nothing is saved for a bad value). #>
    if ($script:Filling) { return '' }
    $ui = $script:UI; $s = $script:Settings
    $bad = ''
    foreach ($p in 'Day', 'Night') { foreach ($part in 'Apps', 'System') { foreach ($v in 'Light', 'Dark', 'Leave') { if ($ui["$p$part$v"].IsChecked) { $s["$p$part"] = $v } } } }
    $s.Mode = if ($ui.ModeSun.IsChecked) { 'Sun' } else { 'Times' }
    foreach ($pair in @(@('TxtDayAt', 'DayAt', 'the day look''s time'), @('TxtNightAt', 'NightAt', 'the night look''s time'))) {
        $c = ConvertTo-Clock $ui[$pair[0]].Text
        if ($c) { $s[$pair[1]] = Format-Clock $c } elseif (-not $bad) { $bad = "Type $($pair[2]) like 07:00." }
    }
    $pl = [string]$ui.CmbPlace.SelectedItem
    $s.Place = if ($script:Places.Contains($pl)) { $pl } else { '' }
    foreach ($pair in @(@('TxtLat', 'Lat', 90, 'The latitude'), @('TxtLon', 'Lon', 180, 'The longitude'))) {
        $t = $ui[$pair[0]].Text.Trim()
        $v = Get-Number $t
        if (-not $t) { $s[$pair[1]] = '' } elseif ($null -ne $v -and [Math]::Abs($v) -le $pair[2]) { $s[$pair[1]] = $v.ToString($script:Inv) }
        elseif (-not $bad -and $pl -eq 'Somewhere else') { $bad = "$($pair[3]): a number from -$($pair[2]) to $($pair[2]), such as 53.48." }
    }
    foreach ($pair in @(@('TxtRiseOff', 'RiseOffset'), @('TxtSetOff', 'SetOffset'))) {
        $t = $ui[$pair[0]].Text.Trim()
        if (-not $t) { $s[$pair[1]] = '0' } elseif ($t -match '^[-+]?\d{1,3}$' -and [Math]::Abs([int]$t) -le 240) { $s[$pair[1]] = "$([int]$t)" }
        elseif (-not $bad) { $bad = 'The minutes: a whole number from -240 to 240, such as 30 or -15.' }
    }
    Save-AppSetting
    return $bad
}

function Invoke-FormChange {
    <# Something on the window changed: save it, keep the task in step, and show what's due. #>
    if ($script:Filling) { return }
    Update-ModePanels
    $bad = Save-Form
    if ($bad) { Set-Status $bad 'Bad'; Show-Now; return }
    if ($script:Settings.Auto -eq 'True' -and -not (Get-Wanted).Problem) {
        $w = Get-Wanted
        $t = Update-SwitchTask $(if ($w.Held) { $w.HoldUntil } else { $w.Next })
        if ($t) { Set-Status $t 'Bad'; Show-Now; return }
    }
    Set-Status 'Saved.' 'Good'
    Show-Now
}

function Set-Auto([bool]$On) {
    if ($script:Filling) { return }
    if ($On) {
        if ($bad = Save-Form) { Set-Status $bad 'Bad'; $script:Filling = $true; $script:UI.ChkAuto.IsChecked = $false; $script:Filling = $false; return }
        $w = Get-Wanted
        if ($w.Problem) { Set-Status $w.Problem 'Bad'; $script:Filling = $true; $script:UI.ChkAuto.IsChecked = $false; $script:Filling = $false; return }
        $script:Settings.Auto = 'True'
        $r = Invoke-Switch
        if ($r.Problem) { Set-Status $r.Problem 'Warn' } else { Set-Status "Switching automatically. The $($r.Wanted.Phase.ToLowerInvariant()) look is on now." 'Good' }
    } else {
        $script:Settings.Auto = 'False'; Save-AppSetting
        $p = Remove-SwitchTask
        if ($p) { Set-Status $p 'Bad' } else { Set-Status 'Automatic switching is off, and its task has gone from Task Scheduler.' 'Good' }
    }
    Show-Now
}

function Set-LookByHand([string]$Phase) {
    <# Day look now / Night look now / Put it on now: on until the timetable's next switch. #>
    $sch = Get-Schedule
    if (-not $sch.Problem -and $sch.Phase -ne $Phase -and $sch.Next) {
        $script:Settings.HoldPhase = $Phase; $script:Settings.HoldUntil = $sch.Next.ToString('yyyy-MM-dd HH:mm')
    } else { $script:Settings.HoldPhase = ''; $script:Settings.HoldUntil = '' }   # it's the look that's due anyway
    $p = Set-Look $Phase -Force -Why 'by hand'
    if ($script:Settings.Auto -eq 'True' -and -not $sch.Problem) {
        $t = Update-SwitchTask $(if ($script:Settings.HoldUntil) { [datetime]::ParseExact($script:Settings.HoldUntil, 'yyyy-MM-dd HH:mm', $script:Inv) } else { $sch.Next })
        if ($t) { $p = "$p $t".Trim() }
    }
    if ($p) { Set-Status $p 'Warn' } else { Set-Status "The $($Phase.ToLowerInvariant()) look is on$(if ($script:Settings.HoldUntil) { " until $(Format-When ([datetime]::ParseExact($script:Settings.HoldUntil, 'yyyy-MM-dd HH:mm', $script:Inv)))" })." 'Good' }
    Show-Now
}

function Reset-ToTimetable {
    $script:Settings.HoldPhase = ''; $script:Settings.HoldUntil = ''
    $r = Invoke-Switch -Force
    if ($r.Problem) { Set-Status $r.Problem 'Warn' } else { Set-Status "Back to the timetable: the $($r.Wanted.Phase.ToLowerInvariant()) look is on." 'Good' }
    Show-Now
}

function Select-Wallpaper([string]$Phase) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = "Choose the $($Phase.ToLowerInvariant()) look's wallpaper"; $dlg.Filter = 'Pictures|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff;*.jfif|All files|*.*'
    $cur = $script:Settings["$($Phase)Wallpaper"]
    $dlg.InitialDirectory = if ($cur -and (Test-Path -LiteralPath (Split-Path -Parent $cur))) { Split-Path -Parent $cur } else { [Environment]::GetFolderPath('MyPictures') }
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Settings["$($Phase)Wallpaper"] = $dlg.FileName; Save-AppSetting; Show-Form
    Set-Status "The $($Phase.ToLowerInvariant()) look's wallpaper: $(Split-Path -Leaf $dlg.FileName). Put it on now to see it." 'Good'
}

function Select-Theme([string]$Phase) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = "Choose a theme file for the $($Phase.ToLowerInvariant()) look"; $dlg.Filter = 'Windows themes (*.theme)|*.theme'
    $mine = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Themes'
    $dlg.InitialDirectory = if (Test-Path -LiteralPath $mine) { $mine } else { Join-Path $env:SystemRoot 'Resources\Themes' }
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Settings["$($Phase)Theme"] = $dlg.FileName; Save-AppSetting; Show-Form
    Set-Status "The $($Phase.ToLowerInvariant()) look's theme: $([IO.Path]::GetFileNameWithoutExtension($dlg.FileName))." 'Good'
}
#endregion SCREEN


# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
$script:StartLook = $script:Settings.Look
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1180, $area.Width * 0.62))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(860, $area.Height * 0.86))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    if ($script:AppIcon) { $window.Icon = $script:AppIcon }
    $ui = @{}
    $names = @('ImgLogo', 'TxtSummary', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'BtnDayNow', 'BtnNightNow', 'BtnBack', 'TxtGlyph', 'TxtPhase', 'TxtNext', 'TxtWindows',
               'ModeTimes', 'TimesPanel', 'TxtDayAt', 'TxtNightAt', 'ModeSun', 'SunPanel', 'CmbPlace', 'LatLonPanel', 'TxtLat', 'TxtLon', 'TxtRiseOff', 'TxtSetOff', 'TxtSunToday',
               'ChkAuto', 'TxtTask', 'TxtNoHistory', 'LstHistory')
    foreach ($p in 'Day', 'Night') {
        $names += "Btn$($p)Try", "$($p)WallNone", "$($p)WallImage", "Btn$($p)Wall", "Btn$($p)NoWall", "$($p)WallName", "Btn$($p)NoTheme", "Btn$($p)Theme", "$($p)ThemeName"
        foreach ($part in 'Apps', 'System') { foreach ($v in 'Light', 'Dark', 'Leave') { $names += "$p$part$v" } }
    }
    foreach ($n in $names) { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Day-And-Night-Look-Switcher.png'
    [void]$ui.CmbPlace.Items.Add('Pick a place')
    foreach ($k in ($script:Places.Keys | Sort-Object)) { [void]$ui.CmbPlace.Items.Add($k) }
    [void]$ui.CmbPlace.Items.Add('Somewhere else')
    Show-Form

    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnDayNow.Add_Click({ Invoke-Safely { Set-LookByHand 'Day' } })
    $ui.BtnNightNow.Add_Click({ Invoke-Safely { Set-LookByHand 'Night' } })
    $ui.BtnDayTry.Add_Click({ Invoke-Safely { Set-LookByHand 'Day' } })
    $ui.BtnNightTry.Add_Click({ Invoke-Safely { Set-LookByHand 'Night' } })
    $ui.BtnBack.Add_Click({ Invoke-Safely { Reset-ToTimetable } })
    foreach ($p in 'Day', 'Night') {
        foreach ($part in 'Apps', 'System') { foreach ($v in 'Light', 'Dark', 'Leave') { $ui["$p$part$v"].Add_Checked({ Invoke-Safely { Invoke-FormChange } }) } }
        $ui["Btn$($p)Wall"].Tag = $p; $ui["Btn$($p)Wall"].Add_Click({ $ph = $this.Tag; Invoke-Safely { Select-Wallpaper $ph } })
        $ui["Btn$($p)NoWall"].Tag = $p; $ui["Btn$($p)NoWall"].Add_Click({ $script:Settings["$($this.Tag)Wallpaper"] = ''; Save-AppSetting; Show-Form; Set-Status 'The wallpaper is left as it is for that look.' 'Good' })
        $ui["Btn$($p)Theme"].Tag = $p; $ui["Btn$($p)Theme"].Add_Click({ $ph = $this.Tag; Invoke-Safely { Select-Theme $ph } })
        $ui["Btn$($p)NoTheme"].Tag = $p; $ui["Btn$($p)NoTheme"].Add_Click({ $script:Settings["$($this.Tag)Theme"] = ''; Save-AppSetting; Show-Form; Set-Status 'No theme file for that look.' 'Good' })
    }
    foreach ($b in $ui.ModeTimes, $ui.ModeSun) { $b.Add_Checked({ Invoke-Safely { Invoke-FormChange } }) }
    foreach ($b in $ui.TxtDayAt, $ui.TxtNightAt, $ui.TxtLat, $ui.TxtLon, $ui.TxtRiseOff, $ui.TxtSetOff) { $b.Add_TextChanged({ Invoke-Safely { Invoke-FormChange } }) }
    $ui.CmbPlace.Add_SelectionChanged({ Invoke-Safely { Invoke-FormChange } })
    $ui.ChkAuto.Add_Click({ Invoke-Safely { Set-Auto ([bool]$ui.ChkAuto.IsChecked) } })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } })

    # Every 30 seconds: what's on and what's next (the task does the switching).
    $script:Tick = New-Object Windows.Threading.DispatcherTimer
    $script:Tick.Interval = [TimeSpan]::FromSeconds(30)
    $script:Tick.Add_Tick({ try { Show-Now } catch { Write-AppLog "Refresh: $($_.Exception.Message)" } })

    $window.Add_ContentRendered({
            Invoke-Safely {
                # A newer version of the app points the task at itself, and puts on the look that's due.
                if ($script:Settings.Auto -eq 'True' -and -not (Get-Wanted).Problem) { $r = Invoke-Switch; if ($r.Problem) { Set-Status $r.Problem 'Warn' } }
                Show-Now
                $script:Tick.Start()
                if ($env:DNL_TEST_HOOK) { . $env:DNL_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            $script:Tick.Stop()
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
