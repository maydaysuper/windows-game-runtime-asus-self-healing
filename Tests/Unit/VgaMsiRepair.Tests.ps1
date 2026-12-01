#requires -version 5.1
# Pester 5 tests for aptv/baptv evidence parsing and the 93347 MSI repair contract.
BeforeAll {
    function Get-ContextValue([string]$Context,[string[]]$Patterns) {
        foreach ($p in $Patterns) {
            try {
                if ($Context -match $p) {
                    if ($matches.ContainsKey('v')) { return [string]$matches['v'] }
                    if ($matches.Count -gt 1) { return [string]$matches[1] }
                }
            } catch {}
        }
        return ''
    }
    function Normalize-VersionText([string]$VersionText) {
        if (-not $VersionText) { return '' }
        $v = $VersionText.Trim()
        if ($v -match '(?<v>\d+\.\d+\.\d+(?:\.\d+)?)') { return [string]$matches['v'] }
        return $v
    }
    $script:Known = @(
        [PSCustomObject]@{Key='VGA';Name='ASUS AURA VGA Component';ProductCode='{71BB96A6-EAC4-45AE-A17D-D3ED43FF1D14}';VerifiedOld='0.0.8.2';VerifiedGood='0.0.8.3';Profile='70216';Exe='AacVGASetup.exe';Group='PV';ExpectedCode='4151'},
        [PSCustomObject]@{Key='VGA93347';Name='ASUS AURA VGA Component';ProductCode='{71BB96A6-EAC4-45AE-A17D-D3ED43FF1D14}';VerifiedOld='0.0.8.3';VerifiedGood='0.0.8.4';Profile='93347';Exe='AacVGASetup.exe';Group='PV';ExpectedCode='4151';RepairMethod='MsiUninstallThenInstall'},
        [PSCustomObject]@{Key='Patriot';Name='Patriot Viper DRAM RGB';ProductCode='{1F9C282E-CCB4-4D8E-A5CB-7B74DFCD8C95}';VerifiedOld='1.0.9.8';VerifiedGood='1.0.9.9';Profile='44074';Exe='AacPatriotDRAMSetup.exe';Group='PV';ExpectedCode='4151'}
    )
    $Known = $script:Known
    $global:Known = $script:Known
    $backend = Join-Path $PSScriptRoot '..\..\WindowsGameRuntimeASUSSelfHealing.WinUI\Backend'
    . (Join-Path $backend 'SnapshotEngine.ps1')
    . (Join-Path $backend 'VgaMsiRepair.ps1')
}

Describe 'Get-ArmouryIncidentFromContext target version parsing' {
    It 'reads aptv as the target version' {
        $line = 'UI code = 4151'
        $ctx = @"
apid = 93347
apn = AacVGASetup
apcv = 0.0.8.3
aptv = 0.0.8.4
Install filepath = C:\Program Files\ASUS\RLSDownload\TUF-RTX5080\4_HAL\93347\AacVGASetup.exe
"@
        $i = Get-ArmouryIncidentFromContext $line $ctx ([datetime]'2026-12-02') 'rls.log'
        $i | Should -Not -BeNullOrEmpty
        $i.Code | Should -Be '4151'
        $i.Profile | Should -Be '93347'
        $i.CurrentVersion | Should -Be '0.0.8.3'
        $i.TargetVersion | Should -Be '0.0.8.4'
        $i.Key | Should -Be 'VGA93347'
        $i.KnownComponent | Should -Be $true
    }

    It 'still reads baptv when the log uses that key' {
        $line = 'UI code = 4151'
        $ctx = @"
ProfileID = 70216
apcv = 0.0.8.2
baptv = 0.0.8.3
AacVGASetup.exe
"@
        $i = Get-ArmouryIncidentFromContext $line $ctx ([datetime]'2026-12-02') 'rls.log'
        $i.TargetVersion | Should -Be '0.0.8.3'
        $i.Key | Should -Be 'VGA'
        $i.KnownComponent | Should -Be $true
    }

    It 'prefers baptv over aptv when both are present' {
        $line = 'error code: 4151'
        $ctx = "baptv = 0.0.8.3`naptv = 9.9.9.9`nProfileID=70216`nAacVGASetup.exe"
        $i = Get-ArmouryIncidentFromContext $line $ctx ([datetime]'2026-12-02') 'rls.log'
        $i.TargetVersion | Should -Be '0.0.8.3'
        $i.Key | Should -Be 'VGA'
    }

    It 'does not treat an unknown profile plus AacVGASetup.exe as the 70216 pair' {
        $line = 'UI code = 4151'
        $ctx = @"
apid = 99999
apcv = 1.2.3.4
aptv = 5.6.7.8
AacVGASetup.exe
"@
        $i = Get-ArmouryIncidentFromContext $line $ctx ([datetime]'2026-12-02') 'rls.log'
        $i.KnownComponent | Should -Be $false
        $i.Key | Should -Be 'DynamicProfile_99999'
    }
}

Describe '93347 pair eligibility contract' {
    It 'Resolve-ArmouryKnownDefinition maps 93347 / 0.0.8.3->0.0.8.4 only to VGA93347' {
        $d = Resolve-ArmouryKnownDefinition '93347' 'AacVGASetup' 'AacVGASetup.exe' '0.0.8.3' '0.0.8.4' 'apid=93347 AacVGASetup.exe'
        $d.Key | Should -Be 'VGA93347'
    }

    It 'keeps Profile 70216 / 0.0.8.2->0.0.8.3 on the original VGA recipe' {
        $d = Resolve-ArmouryKnownDefinition '70216' 'AacVGASetup' 'AacVGASetup.exe' '0.0.8.2' '0.0.8.3' 'ProfileID=70216 AacVGASetup.exe'
        $d.Key | Should -Be 'VGA'
    }

    It 'maps profile 93347 even when versions are not the verified pair, so later gates stay MANUAL' {
        $d = Resolve-ArmouryKnownDefinition '93347' 'AacVGASetup' 'AacVGASetup.exe' '0.0.8.4' '0.0.8.5' 'apid=93347 aptv=0.0.8.5'
        $d.Key | Should -Be 'VGA93347'
        $d.VerifiedOld | Should -Be '0.0.8.3'
        $d.VerifiedGood | Should -Be '0.0.8.4'
        $d.VerifiedOld | Should -Not -Be '0.0.8.4'
        $d.VerifiedGood | Should -Not -Be '0.0.8.5'
    }
}

Describe 'VgaMsiRepair hash and payload selection' {
    It 'aborts when SHA256 does not match' {
        $tmp = Join-Path $TestDrive 'bad.bin'
        [IO.File]::WriteAllText($tmp, 'not-the-package')
        { Assert-FileSha256 $tmp (Get-Vga93347Package).MsiSha256 'AacSetup.msi' } | Should -Throw
    }

    It 'accepts a file whose SHA256 matches the expected value' {
        $tmp = Join-Path $TestDrive 'ok.bin'
        [IO.File]::WriteAllText($tmp, 'ok')
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $tmp).Hash
        Assert-FileSha256 $tmp $hash 'ok.bin' | Should -Be (Convert-HashText $hash)
    }

    It 'selects the 64-bit a1 MSI and refuses a0' {
        $pkg = Get-Vga93347Package
        $a0 = [PSCustomObject]@{Name='a0';Path='a0';Length=7929856;Kind='MSI/OLE';SHA256=('A'*64);ProductCode=$pkg.RejectedProductCode}
        $a1 = [PSCustomObject]@{Name='a1';Path='AacSetup.msi';Length=$pkg.PayloadSize;Kind='MSI/OLE';SHA256=$pkg.MsiSha256;ProductCode=$pkg.ProductCode}
        $sel = Select-Burn64BitMsi @($a0, $a1)
        $sel.Name | Should -Be 'a1'
        { Select-Burn64BitMsi @($a0) } | Should -Throw
        { Select-Burn64BitMsi @($a0, $a1, $a1) } | Should -Throw
    }

    It 'rejects the leftover 0.0.8.3 Package Cache stub hash' {
        Test-RejectedVgaStubHash (Get-Vga93347Package).RejectedStubSha256 | Should -Be $true
        Test-RejectedVgaStubHash (Get-Vga93347Package).BundleSha256 | Should -Be $false
    }
}

Describe 'VgaMsiRepair msiexec sequence and reboot text' {
    It 'uninstalls with /x /qn /norestart and a log, then installs without REINSTALL' {
        $u = Get-VgaMsiUninstallArguments '{71BB96A6-EAC4-45AE-A17D-D3ED43FF1D14}' 'C:\temp\u.log'
        $i = Get-VgaMsiInstallArguments 'C:\temp\AacSetup.msi' 'C:\temp\i.log'
        ($u -join ' ') | Should -Be '/x {71BB96A6-EAC4-45AE-A17D-D3ED43FF1D14} /qn /norestart /l*v C:\temp\u.log'
        ($i -join ' ') | Should -Be '/i C:\temp\AacSetup.msi ARPSYSTEMCOMPONENT=1 /qn /norestart /l*v C:\temp\i.log'
        ($i -join ' ') | Should -Not -Match 'REINSTALL'
        ($i -join ' ') | Should -Not -Match 'AacVGASetup.exe'
        ($u -join ' ') | Should -Not -Match '/quiet'
    }

    It 'treats uninstall 0 or 1605 and install 0 or 3010 as success' {
        Test-VgaMsiUninstallExitCode 0 | Should -Be $true
        Test-VgaMsiUninstallExitCode 1605 | Should -Be $true
        Test-VgaMsiUninstallExitCode 1603 | Should -Be $false
        Test-VgaMsiInstallExitCode 0 | Should -Be $true
        Test-VgaMsiInstallExitCode 3010 | Should -Be $true
        Test-VgaMsiInstallExitCode 1603 | Should -Be $false
    }

    It 'explains that 3010 requires a reboot and a later Update Center check' {
        $msg = Get-VgaMsiRepairRebootMessage
        $msg | Should -Match '重启'
        $msg | Should -Match '更新中心'
    }

    It 'only stops AacVga_UserApp processes, not the Armoury stack' {
        Test-VgaHalLockingProcessName 'AacVga_UserApp' | Should -Be $true
        Test-VgaHalLockingProcessName 'AacVga_UserApp_x64' | Should -Be $true
        Test-VgaHalLockingProcessName 'ArmouryCrate' | Should -Be $false
        Test-VgaHalLockingProcessName 'LightingService' | Should -Be $false
        Test-VgaHalLockingProcessName 'ROGLiveService' | Should -Be $false
    }
}

Describe 'MSI recipe classification' {
    It 'marks only the 93347 definition as MSI uninstall-then-install' {
        Test-IsMsiUninstallThenInstall ([PSCustomObject]@{RepairMethod='MsiUninstallThenInstall'}) | Should -Be $true
        Test-IsMsiUninstallThenInstall ([PSCustomObject]@{RepairMethod=''}) | Should -Be $false
        Test-IsMsiUninstallThenInstall ($script:Known | Where-Object { $_.Key -eq 'VGA' } | Select-Object -First 1) | Should -Be $false
    }
}
