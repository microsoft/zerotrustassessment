Describe "Start-ZtTenantDataExport" {
    BeforeAll {
        $srcRoot = Join-Path $PSScriptRoot "../../src/powershell"
        if (-not (Get-Command Start-ZtTenantDataExport -ErrorAction SilentlyContinue)) {
            if (-not (Get-Module ZeroTrustAssessment -ErrorAction SilentlyContinue)) {
                Import-Module (Join-Path $srcRoot "ZeroTrustAssessment.psd1") -Global 3>$null
            }
            Import-Module (Join-Path $srcRoot "ZeroTrustAssessment.psm1") -Global -Force 3>$null
        }
    }

    BeforeEach {
        $script:workerModules = $null

        Mock -ModuleName ZeroTrustAssessment Import-PSFPowerShellDataFile {
            return @{
                RequiredModules = @(
                    @{ ModuleName = 'PSFramework' }
                    @{ ModuleName = 'OtherDependency' }
                )
            }
        }
        Mock -ModuleName ZeroTrustAssessment Get-Module {
            param($Name)
            return [PSCustomObject]@{ ModuleBase = "/mock/modules/$Name" }
        }
        Mock -ModuleName ZeroTrustAssessment New-PSFRunspaceWorkflow {
            return @{ Data = @{} }
        }
        Mock -ModuleName ZeroTrustAssessment Add-PSFRunspaceWorker {
            param($Modules)
            $script:workerModules = $Modules
        }
        Mock -ModuleName ZeroTrustAssessment Write-PSFRunspaceQueue {}
        Mock -ModuleName ZeroTrustAssessment Start-PSFRunspaceWorkflow {}
    }

    It "Does not explicitly import PSFramework into workflow workers" {
        Start-ZtTenantDataExport -ExportConfig @(@{ Name = 'User' }) -ExportPath '/tmp/export'

        $script:workerModules | Should -Contain '/mock/modules/OtherDependency'
        $script:workerModules | Should -Not -Contain '/mock/modules/PSFramework'
    }
}
