#requires -version 5.1
<#
Safe Armoury Crate launch / install-501 repair.

This does NOT:
- run DDU or uninstall GPU drivers;
- write BIOS / ReBAR / TDR;
- delete Program Files HAL modules;
- download unofficial Armoury Crate packages;
- kill running games.

It restarts missing ASUS services, re-registers already-installed AppX packages,
cleans allow-listed installer leftovers, and tries to start Armoury Crate / Lite.
#>
$ErrorActionPreference='Continue'

function Test-WgrArmouryTempPath([string]$Path) {
    if(-not $Path){return $false}
    try {
        $full=[IO.Path]::GetFullPath($Path).TrimEnd('\')+'\'
        $n=$full.ToLowerInvariant()
        if($n -match 'windowsruntimeasusselfhealing|asus4151|asuscorehal4151|asus_ene_m2_4152|driverstore|windows\\system32|windows\\syswow64'){return $false}
        $roots=@()
        foreach($raw in @($env:TEMP, (Join-Path $env:LOCALAPPDATA 'Temp'), (Join-Path $env:ProgramData 'ASUS'), (Join-Path $env:LOCALAPPDATA 'ASUS'), (Join-Path $env:WINDIR 'Temp'))) {
            if(-not $raw){continue}
            try{$roots += ([IO.Path]::GetFullPath($raw).TrimEnd('\')+'\')}catch{}
        }
        $under=$false
        foreach($root in $roots){if($full.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)){$under=$true;break}}
        if(-not $under){return $false}
        return $n -match 'armoury|aacsetup|crateinstaller|asus.*install'
    } catch { return $false }
}

function Get-WgrArmouryChassisKind {
    $laptopTypes=@(8,9,10,11,12,14,18,21,30,31,32)
    try {
        foreach($e in @(Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue)) {
            foreach($t in @($e.ChassisTypes)) {
                try{if($laptopTypes -contains [int]$t){return 'Laptop'}}catch{}
            }
        }
    } catch {}
    return 'Desktop'
}

function Get-WgrArmouryServiceNames {
    return @(
        'ArmouryCrateService',
        'ROG Live Service',
        'LightingService',
        'asComSvc',
        'AsusAppService',
        'AsusSystemAnalysis',
        'AsusSystemDiagnosis'
    )
}

function Get-WgrArmouryUpdateServiceNames {
    return @(
        'ArmouryLiveUpdate',
        'AsusROGLSLService'
    )
}

function Test-WgrArmouryEventTargetsService([string]$Message,[string]$Name) {
    if(-not $Message -or -not $Name){return $false}
    return [bool]($Message -match ('(?i)(^|[^A-Za-z0-9])'+[regex]::Escape($Name)+'([^A-Za-z0-9]|$)'))
}

function Test-WgrArmouryServiceNeedsRepair {
    param(
        [string]$Name,
        [bool]$Exists,
        [string]$Status,
        [string]$StartType,
        [object[]]$HangEvents,
        [switch]$UpdateErrorActive,
        [switch]$ImageMissing
    )
    if(-not $Exists){return $false}
    if([string]$StartType -eq 'Disabled'){return $true}
    if([string]$Status -match '(?i)Pending'){return $true}
    $hit=@($HangEvents | Where-Object { Test-WgrArmouryEventTargetsService ([string]$_.Message) $Name })
    if($hit.Count -gt 0){return $true}
    if($ImageMissing){return $true}
    if([string]$StartType -eq 'Automatic' -and [string]$Status -ne 'Running'){return $true}
    if($UpdateErrorActive){return $true}
    return $false
}

function Test-WgrArmouryServiceImagePathMissing {
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [object]$PathName,
        [switch]$Queried
    )
    if(-not $Queried){return $false}
    $raw=[string]$PathName
    if([string]::IsNullOrWhiteSpace($raw)){return $true}
    $exe=''
    if($raw -match '^\s*"([^"]+)"'){ $exe=$Matches[1] }
    elseif($raw -match '(?i)^\s*([^"]+?\.exe)'){ $exe=$Matches[1].Trim() }
    else { $exe=($raw.Trim() -split '\s+',2)[0].Trim('"') }
    if([string]::IsNullOrWhiteSpace($exe)){return $true}
    return -not (Test-Path -LiteralPath $exe)
}

function Get-WgrArmouryServiceImagePath([string]$Name) {
    try {
        $escaped=([string]$Name).Replace("'","''")
        $svc=Get-CimInstance -ClassName Win32_Service -Filter "Name='$escaped'" -ErrorAction SilentlyContinue
        if(-not $svc){return $null}
        return [string]$svc.PathName
    } catch { return $null }
}

function Test-WgrArmouryHasCurrentUpdateError([string[]]$Codes) {
    return (@($Codes | Where-Object { [string]$_ -match '^(4151|4152)$' }).Count -gt 0)
}

function Get-WgrArmouryRepairUpdateCodes([object[]]$Incidents) {
    return @($Incidents | Where-Object { [string]$_.Code -match '^(4151|4152)$' } | Select-Object -ExpandProperty Code -Unique)
}

function Get-WgrArmouryCratePlanDecision {
    param(
        [string[]]$ActiveErrorCodes,
        [bool]$LaunchNeeded,
        [bool]$UpdateServicesNeedRepair,
        [bool]$HalEligible
    )
    $hasUpdate=Test-WgrArmouryHasCurrentUpdateError $ActiveErrorCodes
    if($LaunchNeeded -or $UpdateServicesNeedRepair -or $hasUpdate){
        return [PSCustomObject]@{LaunchEligible=$true;NoAction=$false}
    }
    return [PSCustomObject]@{LaunchEligible=$false;NoAction=(-not [bool]$HalEligible)}
}

function Get-WgrArmouryServiceHangEvents {
    param(
        [string[]]$Names,
        [int]$Hours=6
    )
    $out=@()
    $list=@($Names | Where-Object { $_ })
    if($list.Count -eq 0){return $out}
    try {
        $since=(Get-Date).AddHours(-1 * $Hours)
        $evts=@(Get-WinEvent -FilterHashtable @{LogName='System';Id=@(7000,7009,7011,7022);StartTime=$since} -ErrorAction SilentlyContinue | Select-Object -First 80)
        foreach($e in $evts){
            $msg=[string]$e.Message
            foreach($n in $list){
                if(Test-WgrArmouryEventTargetsService $msg $n){
                    $out += [PSCustomObject]@{Id=[int]$e.Id;TimeCreated=$e.TimeCreated;Name=$n;Message=$msg}
                    break
                }
            }
        }
    } catch {}
    return $out
}

function Get-WgrArmouryServiceProcessId([string]$Name) {
    if(-not $Name){return 0}
    try {
        $flt = "Name='$($Name.Replace("'","''"))'"
        $w = Get-CimInstance -ClassName Win32_Service -Filter $flt -ErrorAction Stop
        if($w -and [int]$w.ProcessId -gt 0){return [int]$w.ProcessId}
    } catch {}
    return 0
}

function Stop-WgrArmouryServiceHang([object]$Service,[string]$Name,[int]$StopTimeoutSeconds=5) {
    try { Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue } catch {}
    if($Service){
        try { $Service.WaitForStatus([ServiceProcess.ServiceControllerStatus]::Stopped, [TimeSpan]::FromSeconds($StopTimeoutSeconds)) } catch {}
        try { $Service.Refresh() } catch {}
    }
    $status=''
    if($Service){ $status=[string]$Service.Status }
    if($status -match '(?i)Pending' -or -not $status){
        $procId=Get-WgrArmouryServiceProcessId $Name
        if($procId -gt 0){ try { Stop-Process -Id $procId -Force -ErrorAction Stop } catch {} }
    }
}

function Repair-WgrArmouryService {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [int]$StartTimeoutSeconds=8,
        [int]$StopTimeoutSeconds=5,
        [switch]$RestartIfRunning
    )
    $result=[PSCustomObject]@{Name=$Name;Exists=$false;Ok=$false;Started=$false;Restarted=$false;RecoveredHang=$false;Enabled=$false;Detail=''}
    try { $s=Get-Service -Name $Name -ErrorAction Stop } catch { $result.Detail='服务不存在。'; return $result }
    $result.Exists=$true
    if([string]$s.StartType -eq 'Disabled'){
        try { Set-Service -Name $Name -StartupType Automatic -ErrorAction Stop; $result.Enabled=$true } catch { $result.Detail='无法把已禁用的服务改回自动启动。'; return $result }
        try { $s.Refresh() } catch { try { $s=Get-Service -Name $Name -ErrorAction Stop } catch {} }
    }
    try { $s.Refresh() } catch {}
    if([string]$s.Status -match '(?i)Pending'){
        $result.RecoveredHang=$true
        Stop-WgrArmouryServiceHang $s $Name $StopTimeoutSeconds
        try { $s.Refresh() } catch { try { $s=Get-Service -Name $Name -ErrorAction Stop } catch {} }
    }
    if([string]$s.Status -eq 'Running' -and $RestartIfRunning){
        Stop-WgrArmouryServiceHang $s $Name $StopTimeoutSeconds
        try { $s.Refresh() } catch { try { $s=Get-Service -Name $Name -ErrorAction Stop } catch {} }
        $result.Restarted=$true
    }
    if([string]$s.Status -eq 'Running'){ $result.Ok=$true; return $result }

    $attempts=0
    while($attempts -lt 2 -and [string]$s.Status -ne 'Running'){
        $attempts++
        try { $s.Start() } catch {}
        try {
            $s.WaitForStatus([ServiceProcess.ServiceControllerStatus]::Running, [TimeSpan]::FromSeconds($StartTimeoutSeconds))
            $result.Started=$true
            $result.Ok=$true
            return $result
        } catch {
            try { $s.Refresh() } catch {}
            if([string]$s.Status -match '(?i)Pending' -and $attempts -lt 2){
                $result.RecoveredHang=$true
                Stop-WgrArmouryServiceHang $s $Name $StopTimeoutSeconds
                try { $s.Refresh() } catch { try { $s=Get-Service -Name $Name -ErrorAction Stop } catch {} }
            } else {
                $result.Detail='服务在限定时间内没有进入运行状态。'
            }
        }
    }
    if(-not $result.Detail){$result.Detail='服务在限定时间内没有进入运行状态。'}
    return $result
}


function Get-WgrArmouryAppxPackages {
    $out=@()
    try {
        $pkgs=@(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object {
            [string]$_.Name -match '(?i)ArmouryCrate'
        })
        foreach($p in $pkgs){
            $out += [PSCustomObject]@{
                Name=[string]$p.Name
                Status=[string]$p.Status
                Location=[string]$p.InstallLocation
                Lite=$([string]$p.Name -match '(?i)Lite')
            }
        }
    } catch {}
    return $out
}

function Get-WgrArmouryExecutables {
    $names=@('ArmouryCrate.exe','ArmouryCrate.UserSessionHelper.exe','Armoury Crate.exe','AacApp.exe')
    $found=New-Object System.Collections.Generic.List[string]
    $seen=@{}
    $roots=@()
    foreach($raw in @(
        (Join-Path ${env:ProgramFiles} 'ASUS'),
        (Join-Path ${env:ProgramFiles(x86)} 'ASUS'),
        (Join-Path $env:LOCALAPPDATA 'ASUS'),
        (Join-Path $env:ProgramData 'ASUS')
    )) { if($raw -and (Test-Path -LiteralPath $raw)){ $roots += $raw } }
    foreach($base in @(${env:ProgramFiles}, ${env:ProgramFiles(x86)})){
        if(-not $base -or -not (Test-Path -LiteralPath $base)){continue}
        try {
            foreach($dir in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'ASUS|Armoury|ROG' })){
                $roots += $dir.FullName
            }
        } catch {}
    }
    foreach($root in @($roots | Select-Object -Unique)){
        if($found.Count -ge 8){break}
        try {
            foreach($hit in @(Get-ChildItem -LiteralPath $root -Recurse -File -Depth 3 -ErrorAction SilentlyContinue | Where-Object { $names -contains $_.Name } | Select-Object -First 8)){
                $p=[string]$hit.FullName
                if(-not $p){continue}
                $key=$p.ToLowerInvariant()
                if($seen.ContainsKey($key)){continue}
                $seen[$key]=$true
                [void]$found.Add($p)
            }
        } catch {}
    }
    $apps=Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    if($found.Count -lt 8 -and (Test-Path -LiteralPath $apps)){
        try {
            foreach($hit in @(Get-ChildItem -LiteralPath $apps -File -ErrorAction SilentlyContinue | Where-Object { $names -contains $_.Name })){
                $p=[string]$hit.FullName
                if(-not $p){continue}
                $key=$p.ToLowerInvariant()
                if($seen.ContainsKey($key)){continue}
                $seen[$key]=$true
                [void]$found.Add($p)
            }
        } catch {}
    }
    return @($found)
}

function Test-WgrArmouryError501 {
    $since=(Get-Date).AddHours(-6)
    $roots=@("$env:ProgramData\ASUS","$env:LOCALAPPDATA\ASUS") | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    foreach($root in $roots){
        try {
            $files=@(Get-ChildItem -LiteralPath $root -Recurse -File -Depth 3 -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -ge $since -and $_.Length -lt 8MB -and $_.Extension -match '^\.(log|txt)$' } |
                Sort-Object LastWriteTime -Descending |
                Select-Object -First 80)
            foreach($f in $files){
                try {
                    $tail=@(Get-Content -LiteralPath $f.FullName -Tail 800 -ErrorAction Stop)
                    foreach($line in $tail){
                        if([string]$line -match '(?i)(?:UI\s*code|uicode|error\s*code)\s*[:=]\s*501|\berror\s*501\b'){return $true}
                    }
                } catch {}
            }
        } catch {}
    }
    return $false
}

function Get-WgrArmouryCrateLaunchHealth([switch]$SkipLogScan) {
    $kind=Get-WgrArmouryChassisKind
    $svc=@()
    $allNames=@(@(Get-WgrArmouryServiceNames) + @(Get-WgrArmouryUpdateServiceNames) | Select-Object -Unique)
    foreach($n in $allNames){
        try {
            $s=Get-Service -Name $n -ErrorAction Stop
            $svc += [PSCustomObject]@{Name=$n;Exists=$true;Status=[string]$s.Status;StartType=[string]$s.StartType}
        } catch {
            $svc += [PSCustomObject]@{Name=$n;Exists=$false;Status='Missing';StartType=''}
        }
    }
    $core=@($svc | Where-Object { $_.Name -in @('ArmouryCrateService','ROG Live Service','LightingService') -and $_.Exists })
    $updateNames=@(Get-WgrArmouryUpdateServiceNames)
    $hangEvents=@(Get-WgrArmouryServiceHangEvents -Names $updateNames)
    $updateNeed=$false
    $updateIssue=''
    $updateBad=@()
    foreach($n in $updateNames){
        $row=@($svc | Where-Object { $_.Name -eq $n } | Select-Object -First 1)
        if(-not $row){continue}
        $imageMissing=$false
        if([bool]$row.Exists){
            $pathName=Get-WgrArmouryServiceImagePath $n
            if($null -ne $pathName){
                $imageMissing=Test-WgrArmouryServiceImagePathMissing -PathName $pathName -Queried
            }
        }
        if(Test-WgrArmouryServiceNeedsRepair -Name $n -Exists ([bool]$row.Exists) -Status ([string]$row.Status) -StartType ([string]$row.StartType) -HangEvents $hangEvents -ImageMissing:$imageMissing){
            $updateNeed=$true
            $updateBad += $n
        }
    }
    if($updateNeed){
        $updateIssue='奥创更新服务（'+($updateBad -join '、')+'）无法正常启动，组件更新会出现 4151。'
    }
    $stopped=@($core | Where-Object { $_.Status -ne 'Running' })
    $appx=@(Get-WgrArmouryAppxPackages)
    $exes=@(Get-WgrArmouryExecutables)
    $installed=($core.Count -gt 0 -or $appx.Count -gt 0 -or $exes.Count -gt 0)
    $brokenAppx=@($appx | Where-Object { $_.Status -and $_.Status -ne 'Ok' })
    $runningProc=$false
    try { $runningProc = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '(?i)ArmouryCrate' }).Count -gt 0 } catch {}

    $needsRepair=$false
    $issue=''
    $has501=$false
    if(-not $SkipLogScan){
        try { $has501=[bool](Test-WgrArmouryError501) } catch {}
    }
    if($has501 -and ((-not $installed) -or $stopped.Count -gt 0)){
        $needsRepair=$true
        $issue='安装奥创时出现 501 错误。'
    }
    if($stopped.Count -gt 0){
        $needsRepair=$true
        if(-not $issue){$issue='奥创服务没有在运行，所以软件打不开。'}
    }
    if($installed -and $appx.Count -gt 0 -and $brokenAppx.Count -gt 0){
        $needsRepair=$true
        if(-not $issue){$issue='奥创应用包损坏，所以打不开。'}
    }
    if($installed -and $core.Count -eq 0 -and $exes.Count -gt 0){
        $needsRepair=$true
        if(-not $issue){$issue='奥创文件还在，但服务没装好，所以打不开。'}
    }

    $detail=if($needsRepair){$issue}elseif(-not $installed){'这台电脑还没装奥创，或者已经卸干净了。'}else{'奥创服务正常。'}
    if($kind -eq 'Laptop' -and $needsRepair){$detail += ' 这是笔记本，会按奥创 / 奥创 Lite 现有安装来修。'}

    if($updateNeed -and -not $needsRepair){
        if(-not $detail -or $detail -eq '奥创服务正常。'){ $detail=$updateIssue }
    }
    return [PSCustomObject]@{
        Chassis=$kind
        Installed=$installed
        NeedsRepair=$needsRepair
        Issue=$issue
        Detail=$detail
        Services=$svc
        Appx=$appx
        Executables=$exes
        ProcessRunning=$runningProc
        Has501=$has501
        UpdateServicesNeedRepair=$updateNeed
        UpdateServiceIssue=$updateIssue
    }
}

function Invoke-WgrArmouryLaunchAttempt {
    [CmdletBinding()]
    param(
        [int]$MaxRetries = 3,
        [int]$DelaySeconds = 5,
        [string[]]$Executables,
        [switch]$SkipProcessCheck
    )
    if(-not $SkipProcessCheck){
        try {
            $running=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '(?i)ArmouryCrate' })
            if($running.Count -gt 0){
                return [PSCustomObject]@{Success=$true;Attempts=0;ErrorCode=$null;Error=$null;Path='';AlreadyRunning=$true;ErrorHistory=@()}
            }
        } catch {}
    }
    if($null -eq $Executables){ $Executables = @(Get-WgrArmouryExecutables) }
    $list=@($Executables | Where-Object { $_ })
    if($list.Count -eq 0){
        return [PSCustomObject]@{Success=$false;Attempts=0;ErrorCode=$null;Error='没有找到奥创程序';Path='';AlreadyRunning=$false;ErrorHistory=@()}
    }

    $attempts=0
    $lastError=$null
    $lastCode=$null
    $path=$list[0]
    $exeIndex=0
    $history=@()
    while($attempts -lt $MaxRetries){
        $attempts++
        if($exeIndex -ge $list.Count){ $exeIndex = 0 }
        $path=$list[$exeIndex]
        try {
            Start-Process -FilePath $path -ErrorAction Stop | Out-Null
            return [PSCustomObject]@{Success=$true;Attempts=$attempts;ErrorCode=$null;Error=$null;Path=$path;AlreadyRunning=$false;ErrorHistory=$history}
        } catch {
            $lastError=[string]$_.Exception.Message
            $lastCode=$null
            $cur=$_.Exception
            while($cur){
                if($cur.GetType().FullName -eq 'System.ComponentModel.Win32Exception'){
                    $lastCode=[int]$cur.NativeErrorCode
                    break
                }
                $cur=$cur.InnerException
            }
            if($null -eq $lastCode){
                try { $lastCode = [int]$_.Exception.HResult } catch { $lastCode = $null }
            }
            $history += [PSCustomObject]@{Attempt=$attempts;Path=$path;ErrorCode=$lastCode;Error=$lastError}
            $exeIndex++
            if($attempts -lt $MaxRetries -and $DelaySeconds -gt 0){ Start-Sleep -Seconds $DelaySeconds }
        }
    }
    return [PSCustomObject]@{Success=$false;Attempts=$attempts;ErrorCode=$lastCode;Error=$lastError;Path=$path;AlreadyRunning=$false;ErrorHistory=$history}
}

function Invoke-WgrArmouryCrateSafeRepair {
    param(
        [switch]$CycleUpdateServices,
        [string[]]$ActiveErrorCodes
    )
    $before=Get-WgrArmouryCrateLaunchHealth
    $cycleUpdate=[bool]$CycleUpdateServices -or (Test-WgrArmouryHasCurrentUpdateError $ActiveErrorCodes) -or [bool]$before.UpdateServicesNeedRepair
    $messages=New-Object System.Collections.Generic.List[string]
    $cleaned=0
    $started=0
    $registered=0

    if(Get-Command Invoke-RuntimeAutoRepair -ErrorAction SilentlyContinue){
        try {
            if(Get-Command Update-RuntimeOnlineInfo -ErrorAction SilentlyContinue){try{[void](Update-RuntimeOnlineInfo)}catch{}}
            $blocked=$false
            if(Get-Command Get-EnvironmentPreflight -ErrorAction SilentlyContinue){
                try {
                    $pre=Get-EnvironmentPreflight 'Runtime' ''
                    $blocked=@($pre.Rows | Where-Object { $_.Blocking }).Count -gt 0
                } catch {}
            }
            if($blocked){
                [void]$messages.Add('C++ 运行库这次被环境预检拦住，先不自动修。')
            } else {
                $vr=Invoke-RuntimeAutoRepair
                if($vr.Success){[void]$messages.Add('C++ 运行库已检查。')}
                else{[void]$messages.Add('C++ 运行库已尝试修复。')}
            }
        } catch {
            [void]$messages.Add('C++ 运行库检查已跳过。')
        }
    }

    $tempRoots=@($env:TEMP, (Join-Path $env:LOCALAPPDATA 'Temp'), (Join-Path $env:WINDIR 'Temp'), (Join-Path $env:ProgramData 'ASUS'), (Join-Path $env:LOCALAPPDATA 'ASUS')) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique
    foreach($root in $tempRoots){
        try {
            $items=@(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -match '(?i)(Armoury|AacSetup|CrateInstaller|ASUS.*Install)'
            } | Select-Object -First 40)
            foreach($item in $items){
                if(-not (Test-WgrArmouryTempPath $item.FullName)){continue}
                try {
                    Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
                    $cleaned++
                } catch {}
            }
        } catch {}
    }
    if($cleaned -gt 0){[void]$messages.Add("已清理 $cleaned 处奥创安装残留。")}

    $recovered=0
    foreach($n in @(Get-WgrArmouryServiceNames)){
        $fix=Repair-WgrArmouryService -Name $n -StartTimeoutSeconds 8
        if($fix.Started -or $fix.Enabled){$started++}
        if($fix.RecoveredHang){$recovered++}
    }
    # LiveUpdate can sit in StartPending past the 8s used for core services and then log SCM 7009 at 30s.
    $restarted=0
    foreach($n in @(Get-WgrArmouryUpdateServiceNames)){
        $fix=Repair-WgrArmouryService -Name $n -StartTimeoutSeconds 35 -RestartIfRunning:$cycleUpdate
        if($fix.Started -or $fix.Enabled){$started++}
        if($fix.Restarted){$restarted++}
        if($fix.RecoveredHang){$recovered++}
    }
    if($started -gt 0){[void]$messages.Add("已启动 $started 个奥创相关服务。")}
    if($restarted -gt 0){[void]$messages.Add("已重启 $restarted 个更新服务。")}
    if($recovered -gt 0){[void]$messages.Add("已解除 $recovered 个卡住的服务（含更新服务）。")}

    try {
        $pkgs=@(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { [string]$_.Name -match '(?i)ArmouryCrate' })
        if($pkgs.Count -eq 0){
            try { $pkgs = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { [string]$_.Name -match '(?i)ArmouryCrate' }) } catch {}
        }
        $seen=@{}
        foreach($p in $pkgs){
            $key=[string]$p.PackageFullName
            if(-not $key -or $seen.ContainsKey($key)){continue}
            $seen[$key]=$true
            $manifest=Join-Path ([string]$p.InstallLocation) 'AppxManifest.xml'
            if(Test-Path -LiteralPath $manifest){
                try { Add-AppxPackage -DisableDevelopmentMode -Register $manifest -ErrorAction Stop; $registered++ } catch {}
            }
            if(Get-Command Reset-AppxPackage -ErrorAction SilentlyContinue){
                $st=[string]$p.Status
                if($st -and $st -ne 'Ok'){
                    try { Reset-AppxPackage -Package $p -ErrorAction SilentlyContinue | Out-Null } catch {}
                }
            }
        }
    } catch {}
    if($registered -gt 0){[void]$messages.Add("已重新注册 $registered 个奥创应用。")}

    $launch=Invoke-WgrArmouryLaunchAttempt -MaxRetries 3 -DelaySeconds 5
    if($launch.AlreadyRunning){[void]$messages.Add('奥创已经在运行。')}
    elseif($launch.Success){[void]$messages.Add("已打开奥创（第 $($launch.Attempts) 次成功）。")}
    elseif($launch.ErrorCode){[void]$messages.Add("打开奥创失败，错误码 $($launch.ErrorCode)。")}
    elseif($launch.Error){[void]$messages.Add('打开奥创失败。')}

    if($launch.Success -and -not $launch.AlreadyRunning){
        $deadline=(Get-Date).AddSeconds(2)
        while((Get-Date) -lt $deadline){
            $running=@()
            try { $running=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '(?i)ArmouryCrate' }) } catch {}
            if($running.Count -gt 0){ break }
            Start-Sleep -Milliseconds 200
        }
    }
    $after=Get-WgrArmouryCrateLaunchHealth
    $ok=(-not [bool]$after.NeedsRepair -and -not [bool]$after.UpdateServicesNeedRepair)
    if($ok){[void]$messages.Add('奥创现在可以打开。')}
    elseif(-not $after.Installed){[void]$messages.Add('安装残留已处理。请再运行一次奥创官方安装包。')}
    elseif([bool]$after.UpdateServicesNeedRepair){[void]$messages.Add('更新服务仍未恢复。若服务文件已经损坏，全自动修复不能代替该组件重装；请先重启，再在奥创更新中心重试。')}
    else{[void]$messages.Add('还没有完全恢复。请再点一次全自动修复，或再运行奥创官方安装包。')}
    if($ok -and ($cycleUpdate -or [bool]$before.UpdateServicesNeedRepair)){[void]$messages.Add('请再打开奥创更新中心，重试刚才失败的组件。')}

    $detail=($messages | Where-Object { $_ }) -join ' '
    if(-not $detail){$detail='奥创安装/启动修复已跑完。'}
    $launched=[bool]$launch.Success
    return [PSCustomObject]@{
        Success=$ok -or $cleaned -gt 0 -or $started -gt 0 -or $registered -gt 0 -or $launched
        Detail=$detail
        State=$(if($ok){'COMPLETED'}else{'NEEDS_ATTENTION'})
        Before=$before
        After=$after
        LaunchAttempt=$launch
        Safety=[PSCustomObject]@{AutomaticDDU=$false;DriverRemoval=$false;BiosWrites=$false;HalDeletion=$false}
    }
}
