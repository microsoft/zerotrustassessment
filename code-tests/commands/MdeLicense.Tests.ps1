Describe 'Defender for Business license compatibility' {
    BeforeAll {
        $srcRoot = Join-Path $PSScriptRoot '../../src/powershell'
        if (-not ('ZtTest' -as [type])) { . (Join-Path $srcRoot 'classes/ZtTest.ps1') }
        . (Join-Path $srcRoot 'private/license/Test-ZtLicense.ps1')
        $script:ids = @(41045, 41049, 41050, 41051, 41053, 41054, 41055, 41059, 41060, 41061, 41062, 41121, 61024)
        foreach ($id in $script:ids) {
            . (Join-Path $srcRoot "tests/Test-Assessment.$id.ps1")
        }
    }

    It 'accepts MDE_SMB for each affected assessment with any required Intune plan' {
        foreach ($id in $script:ids) {
            $metadata = (Get-Command "Test-Assessment-$id").ScriptBlock.Attributes | Where-Object { $_ -is [ZtTest] }
            Test-ZtLicense -CompatibleLicense $metadata.CompatibleLicense -CurrentLicense @('MDE_SMB', 'INTUNE_A') |
                Should -BeTrue -Because "assessment $id should accept Defender for Business"
        }
    }

    It 'still requires Intune for the compound assessment gates' {
        foreach ($id in @(41049, 41051)) {
            $metadata = (Get-Command "Test-Assessment-$id").ScriptBlock.Attributes | Where-Object { $_ -is [ZtTest] }
            Test-ZtLicense -CompatibleLicense $metadata.CompatibleLicense -CurrentLicense @('MDE_SMB') |
                Should -BeFalse -Because "assessment $id also requires Intune"
            Test-ZtLicense -CompatibleLicense $metadata.CompatibleLicense -CurrentLicense @('INTUNE_A') |
                Should -BeFalse -Because "assessment $id also requires Defender"
            Test-ZtLicense -CompatibleLicense $metadata.CompatibleLicense -CurrentLicense @('INTUNE_A', 'WINDEFATP') |
                Should -BeTrue -Because "assessment $id must continue to accept Defender for Endpoint"
        }
    }

    It 'does not accept an unrelated plan for the affected assessments' {
        foreach ($id in $script:ids) {
            $metadata = (Get-Command "Test-Assessment-$id").ScriptBlock.Attributes | Where-Object { $_ -is [ZtTest] }
            Test-ZtLicense -CompatibleLicense $metadata.CompatibleLicense -CurrentLicense @('UNRELATED_PLAN') |
                Should -BeFalse -Because "assessment $id requires a compatible plan"
        }
    }

    It 'continues to accept each previously compatible alternative' {
        $existing = @{
            41045 = @('WINDEFATP', 'MDE_LITE'); 41049 = @('INTUNE_A&WINDEFATP')
            41050 = @('WINDEFATP'); 41051 = @('INTUNE_A&WINDEFATP')
            41053 = @('ATA'); 41054 = @('WINDEFATP', 'MDE_LITE')
            41055 = @('WINDEFATP', 'MDE_LITE'); 41059 = @('WINDEFATP')
            41060 = @('ATA'); 41061 = @('WINDEFATP', 'MDE_LITE', 'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_S_STANDALONE')
            41062 = @('WINDEFATP'); 41121 = @('WINDEFATP', 'MDE_LITE', 'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_S_STANDALONE')
            61024 = @('WIN_DEF_ATP', 'MDATP_XPLAT', 'ATA', 'ADALLOM_STANDALONE', 'THREAT_INTELLIGENCE', 'IDENTITY_THREAT_PROTECTION', 'IDENTITY_THREAT_PROTECTION_FOR_EMS_E5', 'SPE_E5')
        }
        foreach ($id in $script:ids) {
            $metadata = (Get-Command "Test-Assessment-$id").ScriptBlock.Attributes | Where-Object { $_ -is [ZtTest] }
            foreach ($plan in $existing[$id]) {
                Test-ZtLicense -CompatibleLicense $metadata.CompatibleLicense -CurrentLicense ($plan -split '&') |
                    Should -BeTrue -Because "assessment $id must continue to accept $plan"
            }
        }
    }
}
