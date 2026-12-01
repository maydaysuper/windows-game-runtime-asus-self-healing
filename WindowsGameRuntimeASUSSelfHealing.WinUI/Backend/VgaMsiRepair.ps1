#requires -version 5.1
# VgaMsiRepair.ps1 — hash-locked Profile 93347 / 0.0.8.3 -> 0.0.8.4 VGA repair.
# Dotsourced by RepairCenter.ps1 after BuildInfo validation. Do not run directly.
#
# Verified on MayOs (TUF-RTX5080, Armoury Crate 6.7.6.0): uninstall the registered
# MSI, then install the 64-bit AacSetup.msi extracted from the official zip.
# Do not run the Burn bundle silently, do not use REINSTALL-only, leftover 0.0.8.3 Package Cache
# stubs, the official ASUS Uninstall Tool, or an Armoury Crate downgrade.

$script:Vga93347Package = [PSCustomObject]@{
    Key='VGA93347'
    DisplayName='ASUS AURA VGA Component'
    Profile='93347'
    ProductCode='{71BB96A6-EAC4-45AE-A17D-D3ED43FF1D14}'
    UpgradeCode='{23996BBA-BB33-4E85-BF15-769023CC3E78}'
    PackageCode='{E27EDBE3-3EAF-4904-AEA3-6BCBD21D19C9}'
    VerifiedOld='0.0.8.3'
    VerifiedGood='0.0.8.4'
    ExpectedCode='4151'
    ExeName='AacVGASetup.exe'
    MsiName='AacSetup.msi'
    PayloadId='a1'
    PayloadSize=17158144
    RejectedPayloadId='a0'
    RejectedProductCode='{2D86376D-4593-43DA-8C5A-A75DCC45975C}'
    ZipUrl='https://dlcdn-rogboxbu2.asus.com.cn/pub/ASUS/APService/Gaming/SYS/ROGS/93347-HOAPU5-3332cebdb44b0e9babd45f95420c472e.zip'
    ZipSha256='2D0A8431A7C927A2CB9979C852389A431414D85A80D67E7920DE9C2F2C627317'
    ZipMd5='3332CEBDB44B0E9BABD45F95420C472E'
    BundleSha256='FD77ADA99A69EF8038E2D53F3B27369A75F70DE9D21E51661E08139012064E5D'
    MsiSha256='C640DD2B592674F068249C3CCDE906AC8A62ABA24658ED3FF8B35F650D1CF0DF'
    RejectedStubSha256='4250D2B852B5977BCF06364F776AE6BCE469B70E51952CEDB90DD09F0A76E75F'
    RepairMethod='MsiUninstallThenInstall'
    InstallRoot=(Join-Path $env:ProgramFiles 'ASUS\AacVGAHal')
}

function Get-Vga93347Package { return $script:Vga93347Package }

function Test-IsMsiUninstallThenInstall([object]$Def) {
    return ([string]$Def.RepairMethod -eq 'MsiUninstallThenInstall')
}

function Convert-HashText([string]$Hash) {
    if (-not $Hash) { return '' }
    return $Hash.Trim().ToUpperInvariant()
}

function Assert-FileSha256([string]$Path,[string]$Expected,[string]$Label) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { throw "$Label 不存在，已中止：$Path" }
    $actual = Convert-HashText ((Get-FileHash -Algorithm SHA256 -LiteralPath $Path -ErrorAction Stop).Hash)
    $expect = Convert-HashText $Expected
    if ($actual -ne $expect) { throw "$Label 哈希不匹配，已中止。actual=$actual expected=$expect" }
    return $actual
}

function Assert-FileMd5([string]$Path,[string]$Expected,[string]$Label) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { throw "$Label 不存在，已中止：$Path" }
    $actual = Convert-HashText ((Get-FileHash -Algorithm MD5 -LiteralPath $Path -ErrorAction Stop).Hash)
    $expect = Convert-HashText $Expected
    if ($actual -ne $expect) { throw "$Label MD5 不匹配，已中止。actual=$actual expected=$expect" }
    return $actual
}

function Test-RejectedVgaStubHash([string]$Hash) {
    return (Convert-HashText $Hash) -eq (Convert-HashText $script:Vga93347Package.RejectedStubSha256)
}

function Get-FileKindFromHeader([string]$Path) {
    $fs = [IO.File]::OpenRead($Path)
    try {
        $buf = New-Object byte[] 8
        $null = $fs.Read($buf, 0, 8)
    } finally { $fs.Close() }
    if ($buf[0] -eq 0xD0 -and $buf[1] -eq 0xCF -and $buf[2] -eq 0x11 -and $buf[3] -eq 0xE0) { return 'MSI/OLE' }
    if ($buf[0] -eq 0x4D -and $buf[1] -eq 0x5A) { return 'PE' }
    if ($buf[0] -eq 0x4D -and $buf[1] -eq 0x53 -and $buf[2] -eq 0x43 -and $buf[3] -eq 0x46) { return 'CAB' }
    if ($buf[0] -eq 0x50 -and $buf[1] -eq 0x4B) { return 'ZIP' }
    return 'unknown'
}

function Select-Burn64BitMsi([object[]]$Candidates) {
    $pkg = $script:Vga93347Package
    $expect = Convert-HashText $pkg.MsiSha256
    $hits = @($Candidates | Where-Object {
        (Convert-HashText ([string]$_.SHA256)) -eq $expect -and
        [int64]$_.Length -eq [int64]$pkg.PayloadSize -and
        [string]$_.Kind -eq 'MSI/OLE'
    })
    if ($hits.Count -ne 1) {
        $a0 = @($Candidates | Where-Object { [string]$_.Name -eq [string]$pkg.RejectedPayloadId -or [string]$_.ProductCode -eq [string]$pkg.RejectedProductCode })
        if ($a0.Count -gt 0 -and $hits.Count -eq 0) { throw '只找到 32 位 MSI 载荷 a0，已中止。必须使用 64 位 a1 / AacSetup.msi。' }
        throw "未能唯一选定 64 位 AacSetup.msi（期望 SHA256=$expect Size=$($pkg.PayloadSize)）。"
    }
    return $hits[0]
}

function Get-VgaMsiUninstallArguments([string]$ProductCode,[string]$LogPath) {
    return @('/x', $ProductCode, '/qn', '/norestart', '/l*v', $LogPath)
}

function Get-VgaMsiInstallArguments([string]$MsiPath,[string]$LogPath) {
    return @('/i', $MsiPath, 'ARPSYSTEMCOMPONENT=1', '/qn', '/norestart', '/l*v', $LogPath)
}

function Test-VgaMsiUninstallExitCode([int]$Code) { return ($Code -in 0,1605) }
function Test-VgaMsiInstallExitCode([int]$Code) { return ($Code -in 0,3010) }

function Get-VgaMsiRepairRebootMessage {
    return '安装已完成，但需要先重启电脑。重启后再打开奥创更新中心，确认 4151 是否还在。'
}

function Test-VgaHalLockingProcessName([string]$Name) {
    if (-not $Name) { return $false }
    return ($Name -match '(?i)^AacVga_UserApp(_x64)?$')
}

function Get-MscfCabinetRanges([string]$Path) {
    $fs = [IO.File]::OpenRead($Path)
    try {
        $len = $fs.Length
        $buf = New-Object byte[] 1024
        $carry = New-Object byte[] 3
        $carryLen = 0
        $offset = [int64]0
        $ranges = @()
        while ($offset -lt $len) {
            $read = $fs.Read($buf, 0, $buf.Length)
            if ($read -le 0) { break }
            $window = New-Object byte[] ($carryLen + $read)
            if ($carryLen -gt 0) { [Array]::Copy($carry, 0, $window, 0, $carryLen) }
            [Array]::Copy($buf, 0, $window, $carryLen, $read)
            for ($i=0; $i -le $window.Length-4; $i++) {
                if ($window[$i] -eq 0x4D -and $window[$i+1] -eq 0x53 -and $window[$i+2] -eq 0x43 -and $window[$i+3] -eq 0x46) {
                    $abs = $offset - $carryLen + $i
                    $ranges += ,[int64]$abs
                }
            }
            $keep = [Math]::Min(3, $read)
            [Array]::Copy($buf, $read-$keep, $carry, 0, $keep)
            $carryLen = $keep
            $offset += $read
        }
        return @($ranges)
    } finally { $fs.Close() }
}

function Get-CabinetSizeAt([string]$Path,[int64]$Offset) {
    $fs = [IO.File]::OpenRead($Path)
    try {
        $null = $fs.Seek($Offset, 'Begin')
        $hdr = New-Object byte[] 12
        $n = $fs.Read($hdr, 0, 12)
        if ($n -lt 12) { return [int64]0 }
        if (-not ($hdr[0] -eq 0x4D -and $hdr[1] -eq 0x53 -and $hdr[2] -eq 0x43 -and $hdr[3] -eq 0x46)) { return [int64]0 }
        return [int64][BitConverter]::ToUInt32($hdr, 8)
    } finally { $fs.Close() }
}

function Expand-BurnPayloads([string]$BundlePath,[string]$DestDir) {
    if (-not (Test-Path -LiteralPath $BundlePath)) { throw "Burn 包不存在：$BundlePath" }
    $expand = Join-Path $env:SystemRoot 'System32\expand.exe'
    if (-not (Test-Path -LiteralPath $expand)) { throw '找不到 Windows expand.exe，无法解开 Burn 载荷。' }
    New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
    $offsets = @(Get-MscfCabinetRanges $BundlePath)
    if ($offsets.Count -eq 0) { throw '未在 Burn 包中找到 MSCF/CAB 载荷。' }
    $extracted = 0
    $idx = 0
    foreach ($off in $offsets) {
        $size = Get-CabinetSizeAt $BundlePath $off
        if ($size -lt 16 -or ($off + $size) -gt ([IO.FileInfo]$BundlePath).Length) { continue }
        $idx++
        $cab = Join-Path $DestDir ('container_{0}.cab' -f $idx)
        $out = Join-Path $DestDir ('container_{0}' -f $idx)
        New-Item -ItemType Directory -Force -Path $out | Out-Null
        $fs = [IO.File]::OpenRead($BundlePath)
        try {
            $null = $fs.Seek($off, 'Begin')
            $dest = [IO.File]::Create($cab)
            try {
                $left = $size
                $buf = New-Object byte[] 65536
                while ($left -gt 0) {
                    $n = $fs.Read($buf, 0, [int][Math]::Min($buf.Length, $left))
                    if ($n -le 0) { break }
                    $dest.Write($buf, 0, $n)
                    $left -= $n
                }
            } finally { $dest.Close() }
        } finally { $fs.Close() }
        $p = Start-Process -FilePath $expand -ArgumentList @('-F:*', $cab, $out) -Wait -PassThru -WindowStyle Hidden
        if ([int]$p.ExitCode -eq 0) { $extracted++ }
    }
    if ($extracted -eq 0) { throw 'expand.exe 未能解开任何 Burn CAB 载荷。' }
    return $DestDir
}

function Get-ExtractedPayloadCandidates([string]$Root) {
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $kind = Get-FileKindFromHeader $f.FullName
        $sha = ''
        if ($kind -eq 'MSI/OLE') {
            $sha = (Get-FileHash -Algorithm SHA256 -LiteralPath $f.FullName).Hash
        }
        $out += [PSCustomObject]@{
            Name=$f.Name
            Path=$f.FullName
            Length=[int64]$f.Length
            Kind=$kind
            SHA256=$sha
            ProductCode=''
        }
    }
    return @($out)
}

function Stop-VgaHalLockingProcesses {
    $stopped = @()
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        if (Test-VgaHalLockingProcessName $p.ProcessName) {
            try {
                Stop-Process -Id $p.Id -Force -ErrorAction Stop
                $stopped += $p.ProcessName
            } catch {}
        }
    }
    return @($stopped)
}

function Get-VgaMsiStageRoot {
    $root = $script:WorkRoot
    if (-not $root) { $root = Join-Path $env:LOCALAPPDATA 'WindowsGameRuntimeASUSSelfHealing' }
    return (Join-Path $root 'Packages\VGA93347')
}

function Find-LocalVerifiedVgaBundle([string]$PreferredRoot='') {
    $pkg = $script:Vga93347Package
    $expect = Convert-HashText $pkg.BundleSha256
    $roots = @()
    if ($PreferredRoot) { $roots += $PreferredRoot }
    $roots += (Join-Path $env:ProgramFiles 'ASUS\RLSDownload\TUF-RTX5080\4_HAL\93347')
    $stage = Get-VgaMsiStageRoot
    if ($stage) { $roots += $stage }
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter $pkg.ExeName -ErrorAction SilentlyContinue)) {
            try {
                $hash = Convert-HashText ((Get-FileHash -Algorithm SHA256 -LiteralPath $f.FullName).Hash)
                if (Test-RejectedVgaStubHash $hash) { continue }
                if ($hash -eq $expect) { return $f.FullName }
            } catch {}
        }
    }
    return $null
}

function Get-MsiPropertyFromPackage([string]$MsiPath,[string]$Property) {
    if (Get-Command Get-MsiPackageProperty -ErrorAction SilentlyContinue) {
        return [string](Get-MsiPackageProperty $MsiPath $Property)
    }
    return ''
}

function Invoke-MsiexecLogged([string[]]$ArgumentList) {
    $msi = Join-Path $env:SystemRoot 'System32\msiexec.exe'
    $p = Start-Process -FilePath $msi -ArgumentList $ArgumentList -Wait -PassThru
    return [int]$p.ExitCode
}

function Publish-StagedAacSetupMsi([object]$Selected,[string]$StageRoot) {
    $pkg = $script:Vga93347Package
    $msi = Join-Path $StageRoot $pkg.MsiName
    Copy-Item -LiteralPath $Selected.Path -Destination $msi -Force
    [void](Assert-FileSha256 $msi $pkg.MsiSha256 $pkg.MsiName)
    $product = Get-MsiPropertyFromPackage $msi 'ProductCode'
    if ($product -and ($product -ne [string]$pkg.ProductCode)) {
        throw "AacSetup.msi ProductCode 不匹配：actual=$product expected=$($pkg.ProductCode)"
    }
    if ($product -eq [string]$pkg.RejectedProductCode) { throw '拒绝使用 32 位 AacSetup.msi（a0）。' }
    $info = Get-Item -LiteralPath $msi
    if ([int64]$info.Length -ne [int64]$pkg.PayloadSize) { throw "AacSetup.msi 大小不匹配：$($info.Length)" }
    return $msi
}

function Get-OfficialVgaZip([string]$StageRoot) {
    $pkg = $script:Vga93347Package
    $zip = Join-Path $StageRoot ([IO.Path]::GetFileName($pkg.ZipUrl))
    if (Test-Path -LiteralPath $zip) {
        try {
            [void](Assert-FileSha256 $zip $pkg.ZipSha256 '官方 zip')
            [void](Assert-FileMd5 $zip $pkg.ZipMd5 '官方 zip')
            return $zip
        } catch {
            Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
        }
    }
    New-Item -ItemType Directory -Force -Path $StageRoot | Out-Null
    $tmp = $zip + '.partial'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $wc = New-Object Net.WebClient
        try { $wc.DownloadFile($pkg.ZipUrl, $tmp) }
        finally { $wc.Dispose() }
        Move-Item -LiteralPath $tmp -Destination $zip -Force
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw "下载官方 VGA 安装包失败：$($_.Exception.Message)"
    }
    [void](Assert-FileSha256 $zip $pkg.ZipSha256 '官方 zip')
    [void](Assert-FileMd5 $zip $pkg.ZipMd5 '官方 zip')
    return $zip
}

function Get-VerifiedAacSetupMsi {
    $pkg = $script:Vga93347Package
    $stage = Get-VgaMsiStageRoot
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $existing = Join-Path $stage $pkg.MsiName
    if (Test-Path -LiteralPath $existing) {
        try { [void](Assert-FileSha256 $existing $pkg.MsiSha256 $pkg.MsiName); return $existing } catch {
            Remove-Item -LiteralPath $existing -Force -ErrorAction SilentlyContinue
        }
    }

    $bundle = Find-LocalVerifiedVgaBundle
    if (-not $bundle) {
        $zip = Get-OfficialVgaZip $stage
        $extract = Join-Path $stage 'zip'
        if (Test-Path -LiteralPath $extract) { Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $extract | Out-Null
        Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
        $found = @(Get-ChildItem -LiteralPath $extract -Recurse -File -Filter $pkg.ExeName -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($found.Count -eq 0) { throw '官方 zip 里没有 AacVGASetup.exe。' }
        $bundle = $found[0].FullName
    }
    [void](Assert-FileSha256 $bundle $pkg.BundleSha256 $pkg.ExeName)
    if (Test-RejectedVgaStubHash ((Get-FileHash -Algorithm SHA256 -LiteralPath $bundle).Hash)) {
        throw '拒绝使用 Package Cache 中残留的 0.0.8.3 AacVGASetup.exe 桩文件。'
    }

    $payloadRoot = Join-Path $stage 'payload'
    if (Test-Path -LiteralPath $payloadRoot) { Remove-Item -LiteralPath $payloadRoot -Recurse -Force -ErrorAction SilentlyContinue }
    [void](Expand-BurnPayloads $bundle $payloadRoot)
    $candidates = @(Get-ExtractedPayloadCandidates $payloadRoot)
    $selected = Select-Burn64BitMsi $candidates
    return (Publish-StagedAacSetupMsi $selected $stage)
}

function Invoke-Vga93347MsiRepair {
    $pkg = $script:Vga93347Package
    $stage = Get-VgaMsiStageRoot
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $msi = Get-VerifiedAacSetupMsi
    [void](Stop-VgaHalLockingProcesses)

    $uninstallLog = Join-Path $stage 'msiexec-uninstall-0.0.8.3.log'
    $uninstallCode = Invoke-MsiexecLogged (Get-VgaMsiUninstallArguments $pkg.ProductCode $uninstallLog)
    if (-not (Test-VgaMsiUninstallExitCode $uninstallCode)) {
        throw "卸载 ASUS AURA VGA Component 失败，退出码 $uninstallCode。未继续安装。日志：$uninstallLog"
    }

    $installLog = Join-Path $stage 'msiexec-install-0.0.8.4.log'
    $installCode = Invoke-MsiexecLogged (Get-VgaMsiInstallArguments $msi $installLog)
    if (-not (Test-VgaMsiInstallExitCode $installCode)) {
        throw "安装 AacSetup.msi 0.0.8.4 失败，退出码 $installCode。日志：$installLog"
    }

    $rebootRequired = ($installCode -eq 3010)
    $detail = "已按已验证步骤卸载 0.0.8.3 并安装 0.0.8.4（卸载退出码 $uninstallCode，安装退出码 $installCode）。"
    if ($rebootRequired) { $detail = $detail + ' ' + (Get-VgaMsiRepairRebootMessage) }
    return [PSCustomObject]@{
        Success=$true
        UninstallExitCode=$uninstallCode
        InstallExitCode=$installCode
        RebootRequired=$rebootRequired
        MsiPath=$msi
        UninstallLog=$uninstallLog
        InstallLog=$installLog
        Detail=$detail
    }
}
