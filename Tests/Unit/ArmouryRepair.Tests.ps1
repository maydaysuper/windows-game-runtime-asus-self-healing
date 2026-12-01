#requires -version 5.1
# Pester 5 tests for Armoury Crate 501 / launch repair.
BeforeAll {
    $backend = Join-Path $PSScriptRoot '..\..\WindowsGameRuntimeASUSSelfHealing.WinUI\Backend\ArmouryCrateSafeRepair.ps1'
    . $backend
}

Describe 'Test-WgrArmouryTempPath' {
    It 'allows installer leftovers under TEMP' {
        $path = Join-Path $env:TEMP 'ArmouryCrateInstaller'
        Test-WgrArmouryTempPath $path | Should -Be $true
    }
    It 'denies System32' {
        Test-WgrArmouryTempPath 'C:\Windows\System32\ArmourySetup' | Should -Be $false
    }
    It 'denies DriverStore' {
        Test-WgrArmouryTempPath 'C:\Windows\System32\DriverStore\Armoury' | Should -Be $false
    }
}

Describe 'Invoke-WgrArmouryLaunchAttempt' {
    It 'retries until MaxRetries when Start-Process always fails' {
        Mock Start-Process { throw ([System.ComponentModel.Win32Exception]::new(1150)) }
        $result = Invoke-WgrArmouryLaunchAttempt -MaxRetries 3 -DelaySeconds 0 -Executables @('C:\fake\ArmouryCrate.exe') -SkipProcessCheck
        $result.Attempts | Should -Be 3
        $result.Success | Should -Be $false
        $result.AlreadyRunning | Should -Be $false
        $result.Path | Should -Be 'C:\fake\ArmouryCrate.exe'
        $result.ErrorCode | Should -Be 1150
        $result.Error | Should -Not -BeNullOrEmpty
        @($result.ErrorHistory).Count | Should -Be 3
        $result.ErrorHistory[2].ErrorCode | Should -Be 1150
        $result.ErrorHistory[2].Attempt | Should -Be 3
    }
    It 'records mixed Win32 codes in order and keeps the last ErrorCode' {
        $script:codes = @(5, 1150, 2)
        $script:i = 0
        Mock Start-Process {
            $code = $script:codes[$script:i]
            $script:i++
            throw ([System.ComponentModel.Win32Exception]::new($code))
        }
        $result = Invoke-WgrArmouryLaunchAttempt -MaxRetries 3 -DelaySeconds 0 -Executables @('C:\fake\ArmouryCrate.exe') -SkipProcessCheck
        $result.Success | Should -Be $false
        $result.Attempts | Should -Be 3
        $result.ErrorCode | Should -Be 2
        @($result.ErrorHistory).Count | Should -Be 3
        $result.ErrorHistory[0].Attempt | Should -Be 1
        $result.ErrorHistory[0].ErrorCode | Should -Be 5
        $result.ErrorHistory[1].Attempt | Should -Be 2
        $result.ErrorHistory[1].ErrorCode | Should -Be 1150
        $result.ErrorHistory[2].Attempt | Should -Be 3
        $result.ErrorHistory[2].ErrorCode | Should -Be 2
        $result.ErrorHistory[0].Path | Should -Be 'C:\fake\ArmouryCrate.exe'
        $result.ErrorHistory[0].Error | Should -Not -BeNullOrEmpty
    }
    It 'records HResult when the exception is not Win32Exception' {
        Mock Start-Process { throw (New-Object System.InvalidOperationException 'boom') }
        $result = Invoke-WgrArmouryLaunchAttempt -MaxRetries 3 -DelaySeconds 0 -Executables @('C:\fake\ArmouryCrate.exe') -SkipProcessCheck
        $result.Success | Should -Be $false
        $result.Attempts | Should -Be 3
        @($result.ErrorHistory).Count | Should -Be 3
        $result.ErrorCode | Should -Not -BeNullOrEmpty
        $result.ErrorHistory[0].ErrorCode | Should -Be $result.ErrorCode
        $result.ErrorHistory[1].ErrorCode | Should -Be $result.ErrorCode
        $result.ErrorHistory[2].ErrorCode | Should -Be $result.ErrorCode
        $result.Error | Should -Match 'boom'
    }
    It 'rotates executables across retries' {
        Mock Start-Process {
            throw ([System.ComponentModel.Win32Exception]::new(2))
        }
        $result = Invoke-WgrArmouryLaunchAttempt -MaxRetries 3 -DelaySeconds 0 -Executables @('C:\fake\first.exe','C:\fake\second.exe') -SkipProcessCheck
        $result.Success | Should -Be $false
        $result.Attempts | Should -Be 3
        @($result.ErrorHistory).Count | Should -Be 3
        $result.ErrorHistory[0].Path | Should -Be 'C:\fake\first.exe'
        $result.ErrorHistory[1].Path | Should -Be 'C:\fake\second.exe'
        $result.ErrorHistory[2].Path | Should -Be 'C:\fake\first.exe'
        $result.Path | Should -Be 'C:\fake\first.exe'
        $result.ErrorCode | Should -Be 2
    }
    It 'stops after the second attempt succeeds' {
        $script:count = 0
        Mock Start-Process {
            $script:count++
            if ($script:count -lt 2) { throw ([System.ComponentModel.Win32Exception]::new(5)) }
        }
        $result = Invoke-WgrArmouryLaunchAttempt -MaxRetries 3 -DelaySeconds 0 -Executables @('C:\fake\ArmouryCrate.exe') -SkipProcessCheck
        $result.Attempts | Should -Be 2
        $result.Success | Should -Be $true
        @($result.ErrorHistory).Count | Should -Be 1
        $result.ErrorHistory[0].ErrorCode | Should -Be 5
        $result.ErrorCode | Should -Be $null
    }
    It 'records missing executable without retrying' {
        $result = Invoke-WgrArmouryLaunchAttempt -MaxRetries 3 -DelaySeconds 0 -Executables @() -SkipProcessCheck
        $result.Success | Should -Be $false
        $result.Attempts | Should -Be 0
        $result.ErrorCode | Should -Be $null
        $result.Error | Should -Match '没有找到'
        @($result.ErrorHistory).Count | Should -Be 0
    }
}

Describe 'Get-WgrArmouryServiceNames' {
    It 'includes the three core Armoury services' {
        $names = @(Get-WgrArmouryServiceNames)
        $names | Should -Contain 'ArmouryCrateService'
        $names | Should -Contain 'ROG Live Service'
        $names | Should -Contain 'LightingService'
    }
}

Describe 'Get-WgrArmouryUpdateServiceNames' {
    It 'includes the two update pipeline services' {
        $names = @(Get-WgrArmouryUpdateServiceNames)
        $names | Should -Contain 'ArmouryLiveUpdate'
        $names | Should -Contain 'AsusROGLSLService'
        $names | Should -Not -Contain 'ArmouryCrateService'
    }
}

Describe 'Test-WgrArmouryEventTargetsService' {
    It 'matches Event 7009 text for ArmouryLiveUpdate' {
        $msg = 'A timeout was reached (30000 milliseconds) while waiting for the ArmouryLiveUpdate service to connect.'
        Test-WgrArmouryEventTargetsService $msg 'ArmouryLiveUpdate' | Should -Be $true
        Test-WgrArmouryEventTargetsService $msg 'AsusROGLSLService' | Should -Be $false
    }
    It 'does not match a prefix of another service name' {
        $msg = 'The ArmouryLiveUpdateHelper service failed to start.'
        Test-WgrArmouryEventTargetsService $msg 'ArmouryLiveUpdate' | Should -Be $false
    }
}

Describe 'Test-WgrArmouryServiceNeedsRepair' {
    It 'flags a disabled update service' {
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $true -Status 'Stopped' -StartType 'Disabled' -HangEvents @() | Should -Be $true
    }
    It 'flags StartPending as a hang' {
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $true -Status 'StartPending' -StartType 'Automatic' -HangEvents @() | Should -Be $true
    }
    It 'flags a recent Event 7009 even if the service is now stopped' {
        $ev = [PSCustomObject]@{Message='A timeout was reached (30000 milliseconds) while waiting for the ArmouryLiveUpdate service to connect.'}
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $true -Status 'Stopped' -StartType 'Manual' -HangEvents @($ev) | Should -Be $true
    }
    It 'does not flag a healthy manual service that is simply stopped' {
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $true -Status 'Stopped' -StartType 'Manual' -HangEvents @() | Should -Be $false
    }
    It 'flags a stopped update service when a 4151/4152 error is active' {
        Test-WgrArmouryServiceNeedsRepair -Name 'AsusROGLSLService' -Exists $true -Status 'Stopped' -StartType 'Manual' -HangEvents @() -UpdateErrorActive | Should -Be $true
    }
    It 'flags a running update service when a 4151/4152 error is active' {
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $true -Status 'Running' -StartType 'Automatic' -HangEvents @() -UpdateErrorActive | Should -Be $true
    }
    It 'does not flag a missing service as auto-repairable' {
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $false -Status 'Missing' -StartType '' -HangEvents @() -UpdateErrorActive | Should -Be $false
    }
    It 'flags an Automatic update service that is stopped' {
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $true -Status 'Stopped' -StartType 'Automatic' -HangEvents @() | Should -Be $true
    }
    It 'flags a service whose image is missing' {
        Test-WgrArmouryServiceNeedsRepair -Name 'ArmouryLiveUpdate' -Exists $true -Status 'Stopped' -StartType 'Manual' -HangEvents @() -ImageMissing | Should -Be $true
    }
    It 'does not flag Manual+Stopped with no hang, no missing image, and no 4151' {
        Test-WgrArmouryServiceNeedsRepair -Name 'AsusROGLSLService' -Exists $true -Status 'Stopped' -StartType 'Manual' -HangEvents @() | Should -Be $false
    }
}

Describe 'Test-WgrArmouryServiceImagePathMissing' {
    It 'does not assume missing when the path was not queried' {
        Test-WgrArmouryServiceImagePathMissing -PathName $null | Should -Be $false
        Test-WgrArmouryServiceImagePathMissing -PathName '' | Should -Be $false
    }
    It 'flags a queried empty image path' {
        Test-WgrArmouryServiceImagePathMissing -PathName '' -Queried | Should -Be $true
    }
    It 'is false when the quoted image exists' {
        $exe = Join-Path $TestDrive 'ArmouryLiveUpdate.exe'
        Set-Content -LiteralPath $exe -Value 'x'
        Test-WgrArmouryServiceImagePathMissing -PathName ('"{0}" -svc' -f $exe) -Queried | Should -Be $false
    }
    It 'is true when the image file is absent' {
        $exe = Join-Path $TestDrive 'missing-liveupdate.exe'
        Test-WgrArmouryServiceImagePathMissing -PathName $exe -Queried | Should -Be $true
    }
}

Describe 'Test-WgrArmouryHasCurrentUpdateError' {
    It 'is true for a current 4151 or 4152 code' {
        Test-WgrArmouryHasCurrentUpdateError @('4151') | Should -Be $true
        Test-WgrArmouryHasCurrentUpdateError @('501','4152') | Should -Be $true
    }
    It 'is false when those codes are absent' {
        Test-WgrArmouryHasCurrentUpdateError @('501') | Should -Be $false
        Test-WgrArmouryHasCurrentUpdateError @() | Should -Be $false
    }
}

Describe 'Get-WgrArmouryCratePlanDecision' {
    It 'enables auto-repair for a current 4151 even if services look healthy' {
        $d = Get-WgrArmouryCratePlanDecision -ActiveErrorCodes @('4151') -LaunchNeeded $false -UpdateServicesNeedRepair $false -HalEligible $false
        $d.LaunchEligible | Should -Be $true
        $d.NoAction | Should -Be $false
    }
    It 'does not say no-action is required when a 4151 FAIL is current' {
        $d = Get-WgrArmouryCratePlanDecision -ActiveErrorCodes @('4151') -LaunchNeeded $false -UpdateServicesNeedRepair $false -HalEligible $false
        $d.NoAction | Should -Be $false
    }
    It 'keeps no-action when there is no current 4151 and nothing else to repair' {
        $d = Get-WgrArmouryCratePlanDecision -ActiveErrorCodes @() -LaunchNeeded $false -UpdateServicesNeedRepair $false -HalEligible $false
        $d.LaunchEligible | Should -Be $false
        $d.NoAction | Should -Be $true
    }
    It 'enables auto-repair when update services need repair even without a 4151 code' {
        $d = Get-WgrArmouryCratePlanDecision -ActiveErrorCodes @() -LaunchNeeded $false -UpdateServicesNeedRepair $true -HalEligible $false
        $d.LaunchEligible | Should -Be $true
        $d.NoAction | Should -Be $false
    }
}

Describe 'Get-WgrArmouryRepairUpdateCodes' {
    It 'keeps a 4151 from the 180-minute history set' {
        $incidents = @(
            [PSCustomObject]@{Code='4151';ObservedAt=(Get-Date).AddMinutes(-20)},
            [PSCustomObject]@{Code='501';ObservedAt=(Get-Date).AddMinutes(-2)}
        )
        Get-WgrArmouryRepairUpdateCodes $incidents | Should -Be @('4151')
    }
    It 'ignores 4151 that was never passed in (weeks-old logs are outside the 180-minute scan)' {
        $incidents = @(
            [PSCustomObject]@{Code='501';ObservedAt=(Get-Date).AddMinutes(-20)}
        )
        Get-WgrArmouryRepairUpdateCodes $incidents | Should -Be @()
    }
    It 'is empty when there are no incidents' {
        Get-WgrArmouryRepairUpdateCodes @() | Should -Be @()
    }
}
