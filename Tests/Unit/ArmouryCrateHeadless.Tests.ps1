#requires -version 5.1
# Pester 5 tests: empty-group HAL dispatch, 180-minute recipe evidence, HAL failure propagation.
Describe 'Armoury crate headless wiring' {
    BeforeAll {
        function Get-FunctionText([string]$Path,[string]$Name) {
            $tokens=$null;$errors=$null
            $ast=[System.Management.Automation.Language.Parser]::ParseFile($Path,[ref]$tokens,[ref]$errors)
            $fn=$ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name
            },$true) | Select-Object -First 1
            if(-not $fn){ throw "Function $Name not found in $Path" }
            return $fn.Extent.Text
        }
        $backend = Join-Path $PSScriptRoot '..\..\WindowsGameRuntimeASUSSelfHealing.WinUI\Backend'
        $script:Known = @(
            [PSCustomObject]@{Key='VGA';Name='ASUS AURA VGA Component';ProductCode='{71BB96A6-EAC4-45AE-A17D-D3ED43FF1D14}';VerifiedOld='0.0.8.2';VerifiedGood='0.0.8.3';Profile='70216';Exe='AacVGASetup.exe';Group='PV';ExpectedCode='4151'},
            [PSCustomObject]@{Key='VGA93347';Name='ASUS AURA VGA Component';ProductCode='{71BB96A6-EAC4-45AE-A17D-D3ED43FF1D14}';VerifiedOld='0.0.8.3';VerifiedGood='0.0.8.4';Profile='93347';Exe='AacVGASetup.exe';Group='PV';ExpectedCode='4151';RepairMethod='MsiUninstallThenInstall'}
        )
        $Known = $script:Known
        $global:Known = $script:Known
        $script:MockInstalled = '0.0.8.3'
        $script:MockTarget = '0.0.8.4'
        function Get-InstalledVersion([string]$Code) { return $script:MockInstalled }
        function Get-RlsTargetVersion([object]$Def) { return $script:MockTarget }
        function Compare-VersionSafe([string]$Left,[string]$Right) {
            $a = $null; $b = $null
            [void][version]::TryParse($(if($Left){$Left}else{'0.0'}), [ref]$a)
            [void][version]::TryParse($(if($Right){$Right}else{'0.0'}), [ref]$b)
            if(-not $a){ $a = [version]'0.0' }
            if(-not $b){ $b = [version]'0.0' }
            return $a.CompareTo($b)
        }
        . (Join-Path $backend 'SnapshotEngine.ps1')
        function Get-InstalledVersion([string]$Code) { return $script:MockInstalled }
        function Get-RlsTargetVersion([object]$Def) { return $script:MockTarget }
        function Compare-VersionSafe([string]$Left,[string]$Right) {
            $a = $null; $b = $null
            [void][version]::TryParse($(if($Left){$Left}else{'0.0'}), [ref]$a)
            [void][version]::TryParse($(if($Right){$Right}else{'0.0'}), [ref]$b)
            if(-not $a){ $a = [version]'0.0' }
            if(-not $b){ $b = [version]'0.0' }
            return $a.CompareTo($b)
        }

        $rc = Join-Path $backend 'RepairCenter.ps1'
        Invoke-Expression (Get-FunctionText $rc 'Merge-ArmouryCrateHalResult')
        Invoke-Expression (Get-FunctionText $rc 'Invoke-ArmouryCrateRepairHeadless')

        $script:HalGroups = @()
        $script:HalBehavior = 'success'
        function Get-AdminState { $true }
        function Import-ArmouryCrateSafeRepair {}
        function Get-SystemSnapshot { param([switch]$Force) $script:FakeSnap }
        function Test-WgrArmouryHasCurrentUpdateError { $true }
        function Invoke-WgrArmouryCrateSafeRepair {
            param([switch]$CycleUpdateServices,[string[]]$ActiveErrorCodes)
            [PSCustomObject]@{Success=$true;Detail='service cleaned';State='COMPLETED'}
        }
        function Get-ASUSRepairEligibility { param($Group,$Snap) [PSCustomObject]@{Eligible=$true} }
        function Invoke-ASUSRepairHeadless { param([string]$Group)
            $script:HalGroups += $Group
            if ($script:HalBehavior -eq 'throw') { throw 'msiexec hash mismatch' }
            if ($script:HalBehavior -eq 'fail') { return [PSCustomObject]@{Success=$false;Detail='download failed'} }
            [PSCustomObject]@{Success=$true;Detail='MSI uninstall-install VGA93347';State='SuccessPendingVerification'}
        }
    }

    BeforeEach {
        $script:HalGroups = @()
        $script:HalBehavior = 'success'
        $script:MockInstalled = '0.0.8.3'
        $script:MockTarget = '0.0.8.4'
        $script:FakeSnap = [PSCustomObject]@{
            RecommendedGroup='PV'
            ActiveErrorCodes=@('4151')
            Rows=@([PSCustomObject]@{Group='PV';Status='REPAIR';Key='VGA93347'})
            ActiveArmoury=@()
            HistoryArmoury=@()
        }
    }

    Describe 'Empty Group headless path invokes the verified HAL recipe' {
        It 'resolves empty or AUTO Group from RecommendedGroup' {
            $snap = [PSCustomObject]@{RecommendedGroup='PV';Rows=@()}
            Resolve-ArmouryCrateRepairGroup '' $snap | Should -Be 'PV'
            Resolve-ArmouryCrateRepairGroup 'AUTO' $snap | Should -Be 'PV'
        }
        It 'resolves empty Group from a REPAIR row when RecommendedGroup is blank' {
            $snap = [PSCustomObject]@{
                RecommendedGroup=''
                Rows=@([PSCustomObject]@{Group='PV';Status='REPAIR';Key='VGA93347'})
            }
            Resolve-ArmouryCrateRepairGroup '' $snap | Should -Be 'PV'
        }
        It 'empty Group headless path actually invokes the verified HAL / MSI recipe, not only service repair' {
            $r = Invoke-ArmouryCrateRepairHeadless ''
            $script:HalGroups | Should -Be @('PV')
            $r.Success | Should -Be $true
            $r.Detail | Should -Match 'VGA93347'
            $r.Detail | Should -Match 'service cleaned'
        }
    }

    Describe '180-minute HAL recipe evidence' {
        It 'a 4151 in the 16-180 minute window with the exact verified pair produces a VGA93347 REPAIR row when installed is still VerifiedOld' {
            $incident = [PSCustomObject]@{
                Key='VGA93347'
                Code='4151'
                Profile='93347'
                CurrentVersion='0.0.8.3'
                TargetVersion='0.0.8.4'
                ObservedAt=(Get-Date).AddMinutes(-20)
                KnownComponent=$true
                Installer='AacVGASetup.exe'
            }
            $rows = @(Get-DiagnosticRows @($incident))
            $vga = $rows | Where-Object { $_.Key -eq 'VGA93347' } | Select-Object -First 1
            $vga | Should -Not -BeNullOrEmpty
            $vga.Status | Should -Be 'REPAIR'
            $vga.Group | Should -Be 'PV'
        }
        It 'a stale 4151 after a successful upgrade to VerifiedGood is not REPAIR' {
            $script:MockInstalled = '0.0.8.4'
            $script:MockTarget = '0.0.8.4'
            $incident = [PSCustomObject]@{
                Key='VGA93347'
                Code='4151'
                Profile='93347'
                CurrentVersion='0.0.8.3'
                TargetVersion='0.0.8.4'
                ObservedAt=(Get-Date).AddMinutes(-20)
                KnownComponent=$true
                Installer='AacVGASetup.exe'
            }
            $rows = @(Get-DiagnosticRows @($incident))
            $vga = $rows | Where-Object { $_.Key -eq 'VGA93347' } | Select-Object -First 1
            $vga.Status | Should -Not -Be 'REPAIR'
        }
        It 'recipe evidence includes a 20-minute-old 4151 from HistoryArmoury' {
            $snap = [PSCustomObject]@{
                ActiveArmoury=@()
                HistoryArmoury=@([PSCustomObject]@{Key='VGA93347';Code='4151';ObservedAt=(Get-Date).AddMinutes(-20)})
            }
            $ev = @(Get-ArmouryRecipeEvidence $snap)
            $ev.Count | Should -Be 1
            $ev[0].Key | Should -Be 'VGA93347'
        }
    }

    Describe 'HAL failure is not reported as success' {
        It 'If HAL throws, the headless crate repair result is not Success=true' {
            $script:HalBehavior = 'throw'
            $r = Invoke-ArmouryCrateRepairHeadless 'PV'
            $r.Success | Should -Be $false
            $r.Detail | Should -Match 'hash mismatch'
        }
        It 'a failed HAL object is not reported as overall Success=true' {
            $svc = [PSCustomObject]@{Success=$true;Detail='service cleaned';State='COMPLETED'}
            $hal = [PSCustomObject]@{Success=$false;Detail='download failed'}
            $r = Merge-ArmouryCrateHalResult $svc $hal
            $r.Success | Should -Be $false
            $r.Detail | Should -Match 'download failed'
        }
    }
}
