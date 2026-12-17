param (
    [Parameter()]
    [string]
    $ModuleManifestPath,

    [Parameter()]
    [string]
    $RequiredModulesPath,

    [Parameter()]
    [switch]
    $SkipModuleInstallation,

    [Parameter()]
    [switch]
    $SkipLoadMSAL,

    [Parameter()]
    [switch]
    $DoNotUpdatePSModulePath
)

# Initialize-Dependencies.ps1
# This script is run by the module manifest (ScriptsToProcess) before the module is imported.
# It ensures that dependencies are loaded in the correct order to avoid DLL conflicts.
# Specifically, ExchangeOnlineManagement and Az.Accounts/Graph both use Microsoft.Identity.Client.dll.
# It also updates the PSModulePath to include the directory where dependencies are saved,
# and saves required modules if they are not already present.
function Initialize-Dependencies {
    [CmdletBinding()]
    param (
        [Parameter()]
        [string]
        $ModuleManifestPath = (Join-Path -Path $PSScriptRoot -ChildPath "ZeroTrustAssessment.psd1" -Resolve -ErrorAction Stop),

        [Parameter()]
        [string]
        $RequiredModulesPath = $(
            if ($IsLinux -or $IsMacOS) {
                Join-Path -Path $env:HOME -ChildPath ".cache/ZeroTrustAssessment/Modules"
            }
            else {
                Join-Path -Path $env:APPDATA -ChildPath "ZeroTrustAssessment\Modules"
            }
        ),

        [Parameter()]
        [switch]
        $AllowPrerelease,

        # Repositories searched first for the bundled modules: by default, the one ZeroTrustAssessment was installed from.
        # All registered repositories, in PSResourceGet priority order, are the fallback.
        [Parameter()]
        [string[]]
        $Repository = $(
            if (Get-Command -Name Get-InstalledPSResource -ErrorAction Ignore)
            {
                (Get-InstalledPSResource -Name ZeroTrustAssessment -ErrorAction Ignore | Sort-Object -Property Version -Descending | Select-Object -First 1).Repository
            }
        ),

        [Parameter()]
        [switch]
        $SkipModuleInstallation,

        [Parameter()]
        [switch]
        $SkipLoadMSAL= ($Env:SkipLoadMSAL -eq 'true' -or $Env:SkipLoadMSAL -eq '1'),

        [Parameter()]
        [switch]
        $DoNotUpdatePSModulePath
    )

    Write-Verbose -Message "=== Initialize-Dependencies.ps1 Starting ==="

    #region Prepend $Env:PSModulePath with ~\AppData|.cache\ZeroTrustAssessment\Modules
    Write-Verbose -Message ("Setting $Env:PSModulePath to include the {0} for module dependencies..." -f $RequiredModulesPath)
    if (-not (Test-Path -Path $RequiredModulesPath -PathType Container))
    {
        Write-Verbose -Message "RequiredModulesPath path not found: $RequiredModulesPath"
        $RequiredModulesPath =  (New-Item -Path $RequiredModulesPath -ItemType Directory -Force -ErrorAction Stop).FullName
        Write-Verbose -Message "Created output directory: $RequiredModulesPath"
    }
    else
    {
        $RequiredModulesPath = (Get-Item -Path $RequiredModulesPath -ErrorAction Stop).FullName
        Write-Verbose -Message "RequiredModulesPath path already exists: $RequiredModulesPath"
    }

    if (-not $DoNotUpdatePSModulePath.IsPresent)
    {
        Write-Verbose -Message "Updating PSModulePath to include $RequiredModulesPath..."
        $modulePath = $env:PSModulePath.Split([System.IO.Path]::PathSeparator).ForEach{$_.TrimEnd([io.path]::DirectorySeparatorChar)}
        if ($RequiredModulesPath.TrimEnd([io.path]::DirectorySeparatorChar) -notin $modulePath)
        {
            Write-Debug -Message "Adding $RequiredModulesPath to PSModulePath."
            $env:PSModulePath = (@($RequiredModulesPath) + $modulePath) -join [System.IO.Path]::PathSeparator
            Write-Debug -Message "Updated PSModulePath to:`r`n$env:PSModulePath"
        }
        else
        {
            Write-Debug -Message "PSModulePath already contains $RequiredModulesPath. No update needed."
        }
    }
    #endregion

    #region Load module Manifest
    $moduleManifest = Import-PowerShellDataFile -Path $ModuleManifestPath -ErrorAction Stop
    [Microsoft.PowerShell.Commands.ModuleSpecification[]]$requiredModules = $moduleManifest.RequiredModules
    [Microsoft.PowerShell.Commands.ModuleSpecification[]]$externalModuleDependencies = $moduleManifest.PrivateData.ExternalModuleDependencies
    [Microsoft.PowerShell.Commands.ModuleSpecification[]]$xPlatPowerShellRequiredModules = $moduleManifest.PrivateData.XPlatPowerShellRequiredModules
    [Microsoft.PowerShell.Commands.ModuleSpecification[]]$windowsPowerShellRequiredModules = $moduleManifest.PrivateData.WindowsPowerShellRequiredModules

    #region Build list of RequiredModule based on OS
    [Microsoft.PowerShell.Commands.ModuleSpecification[]]$allModuleDependencies = $requiredModules + $xPlatPowerShellRequiredModules
    if ($IsWindows) {
        $allModuleDependencies += $windowsPowerShellRequiredModules.Where({
            $_.Name -notin $allModuleDependencies.Name
        })
    }

    [Microsoft.PowerShell.Commands.ModuleSpecification[]]$requiredModuleToSave = $allModuleDependencies.Where{
        $_.Name -notin $externalModuleDependencies.Name
    }
    #endregion

    if ($IsMacOS -or $IsLinux)
    {
        #region The ZeroTrustAssessment report should be run in Windows.
        # on Non-windows platform, some pillars won't be available, because some required modules only work on Windows PowerShell.
        Write-Host
        Write-Host -Object '⚠️ Warning: For the most complete Zero Trust Assessment results, run this tool on Windows.' -ForegroundColor Yellow
        Write-Host -Object 'Some assessment tests rely on modules (SPO, AIP) that only work with Windows PowerShell (5.1).' -ForegroundColor Yellow
        Write-Host -Object 'If you run the tool on macOS or Linux, a few tests may be skipped.' -ForegroundColor Yellow
        # skipping module installation.
        #endregion
    }

    if (-not $SkipModuleInstallation.IsPresent)
    {
        # NuGet v3 feeds name the version folder with the normalized version (3.1.0.0 -> 3.1.0), and PowerShell skips a
        # folder that doesn't match the manifest's ModuleVersion (PowerShell/PSResourceGet#1908). Align them in the cache.
        $alignModuleVersionFolders = {
            foreach ($moduleFolder in (Get-ChildItem -Path $RequiredModulesPath -Directory -ErrorAction Ignore))
            {
                foreach ($versionFolder in (Get-ChildItem -Path $moduleFolder.FullName -Directory -ErrorAction Ignore))
                {
                    $manifestPath = Join-Path -Path $versionFolder.FullName -ChildPath ('{0}.psd1' -f $moduleFolder.Name)
                    if (-not (Test-Path -Path $manifestPath)) { continue }

                    # Read ModuleVersion from the manifest's AST: Import-PowerShellDataFile rejects valid manifests with
                    # conditional expressions, such as ExchangeOnlineManagement's RootModule.
                    $manifestAst = [System.Management.Automation.Language.Parser]::ParseFile($manifestPath, [ref]$null, [ref]$null)
                    $manifestHashtable = $manifestAst.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $false)
                    $versionValue = $manifestHashtable.KeyValuePairs.Where({ $_.Item1.Value -eq 'ModuleVersion' }, 'First').Item2
                    $declaredVersion = if ($versionValue) { $versionValue.Find({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value }

                    $targetPath = Join-Path -Path $moduleFolder.FullName -ChildPath ([string]$declaredVersion)
                    if ($declaredVersion -and $versionFolder.Name -ne $declaredVersion -and -not (Test-Path -Path $targetPath))
                    {
                        Write-Verbose -Message ('Renaming {0} version folder {1} to {2} to match its manifest.' -f $moduleFolder.Name, $versionFolder.Name, $declaredVersion)
                        try
                        {
                            Rename-Item -Path $versionFolder.FullName -NewName $declaredVersion -ErrorAction Stop
                        }
                        catch
                        {
                            Write-Warning -Message ('Could not rename {0} to {1}, PowerShell may not find {2}: {3}' -f $versionFolder.FullName, $declaredVersion, $moduleFolder.Name, $_)
                        }
                    }
                }
            }
        }

        Write-Host
        Write-Host -Object ('Resolving {0} dependencies...' -f $requiredModuleToSave.Count) -ForegroundColor Green

        # Folders saved earlier (or by hand) from a NuGet v3 feed would otherwise be reported as missing.
        & $alignModuleVersionFolders

        if ($saveModuleCmd = (Get-Command -Name Save-PSResource -ErrorAction Ignore))
        {
            Write-Verbose -Message "Saving required modules using Save-PSResource..."
        }
        elseif ($saveModuleCmd = (Get-Command -Name Save-Module -ErrorAction Ignore))
        {
            Write-Verbose -Message "Saving required modules using Save-Module..."
        }
        else
        {
            Write-Error -Message 'Neither Save-PSResource nor Save-Module is available. Please install the PowerShellGet module to save required modules.'
            return
        }

        foreach ($moduleSpec in $requiredModuleToSave)
        {
            Write-Verbose -Message ("Saving module {0} with version {1}..." -f $moduleSpec.Name, $moduleSpec.Version)
            $isModulePresent = Get-Module -FullyQualifiedName $moduleSpec -ListAvailable -ErrorAction Ignore

            if ($isModulePresent)
            {
                Write-Host -Object ('    ✅ Module {0} found (v{1}).' -f $moduleSpec.Name,$isModulePresent[0].Version) -ForegroundColor Green
                continue
            }

            try
            {
                if ($saveModuleCmd.Name -eq 'Save-PSResource')
                {
                    # To Save-PSResource we need to first Find-PSResource to get the latest available in given range.
                    $findModuleParams = @{
                        Name = $moduleSpec.Name
                        ErrorAction = 'SilentlyContinue'
                        'Prerelease' = $AllowPrerelease.IsPresent
                    }

                    # Find-PSResource uses NuGet version range syntax: https://learn.microsoft.com/en-us/nuget/concepts/package-versioning?tabs=semver20sort#version-ranges
                    if ($moduleSpec.RequiredVersion) {
                        # Absolute required version
                        $findModuleParams['Version'] = '[{0}]' -f $moduleSpec.RequiredVersion
                    }
                    elseif ($moduleSpec.MaximumVersion -and $moduleSpec.Version) {
                        # Minimum and maximum version (exact range) inclusive
                        $findModuleParams['Version'] = '[{0},{1}]' -f $moduleSpec.Version, $moduleSpec.MaximumVersion
                    }
                    elseif ($moduleSpec.MaximumVersion) {
                        # Maximum version inclusive
                        $findModuleParams['Version'] = '(,{0}]' -f $moduleSpec.MaximumVersion
                    }
                    elseif ($moduleSpec.Version) {
                        # Minimum version inclusive
                        $findModuleParams['Version'] = '[{0}, )' -f $moduleSpec.Version
                    }

                    $savePSResourceParams = @{
                        Path = $RequiredModulesPath
                        PassThru = $true
                        ErrorAction = 'SilentlyContinue'
                        TrustRepository = $true
                    }

                    # Search the preferred repositories first, then all registered ones. A repository that errors, or
                    # that lists the module but can't serve it, must not stop the others.
                    $searchScopes = @()
                    if ($Repository) { $searchScopes += , @{ Repository = $Repository } }
                    $searchScopes += , @{}

                    $findErrors = @()
                    $saveErrors = @()
                    $triedRepositories = @()
                    $savedModule = $null
                    foreach ($searchScope in $searchScopes)
                    {
                        if ($searchScope.Repository) { Write-Verbose -Message ("Searching {0} in {1}..." -f $moduleSpec.Name, ($searchScope.Repository -join ', ')) }

                        # Get the latest version of the module in the range specified in Module Specification.
                        # The same version can be listed by several repositories: try each one until it saves.
                        $candidates = @(Find-PSResource @findModuleParams @searchScope -ErrorVariable +findErrors |
                            Where-Object -Property Repository -NotIn -Value $triedRepositories |
                            Sort-Object -Property Version -Descending)
                        if (-not $candidates) { continue }

                        foreach ($candidate in $candidates.Where({ $_.Version -eq $candidates[0].Version }))
                        {
                            $triedRepositories += $candidate.Repository
                            $savedModule = ($candidate | Save-PSResource @savePSResourceParams -ErrorVariable +saveErrors).Where({ $_.Name -eq $moduleSpec.Name },1)
                            if ($savedModule) { break }
                        }

                        if ($savedModule) { break }
                    }

                    if (-not $savedModule)
                    {
                        if ($saveErrors) { throw $saveErrors[-1] }
                        if ($findErrors) { throw $findErrors[-1] }
                        throw ('{0} was not found in any registered repository.' -f $moduleSpec.Name)
                    }

                    Write-Host -Object ('    ⬇️ Module {0} v{1} saved successfully from {2}.' -f $moduleSpec.Name, $savedModule.Version, $candidate.Repository) -ForegroundColor Green
                }
                elseif ($saveModuleCmd.Name -eq 'Save-Module')
                {
                    $saveModuleCmdParams = @{
                        ErrorAction = 'Stop'
                        Force = $true
                        Path = $RequiredModulesPath
                    }

                    if ($AllowPrerelease.IsPresent)
                    {
                        $saveModuleCmdParams['AllowPrerelease'] = $AllowPrerelease.IsPresent
                    }
                    $moduleSpec | &$saveModuleCmd @saveModuleCmdParams
                    Write-Host -Object ('    ⬇️ Module {0} saved successfully.' -f $moduleSpec.Name) -ForegroundColor Green
                }
            }
            catch
            {
                Write-Host -Object ('    ❌ Failed to save module {0}: {1}' -f $moduleSpec.Name, $_) -ForegroundColor Red
            }
        }

        # Same for the modules saved above.
        & $alignModuleVersionFolders
    }

    try {
        # Check if MSAL is already loaded
        $loadedAssemblies = [System.AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'Microsoft.Identity.Client' }

        if ($loadedAssemblies) {
            Write-Verbose -Message "MSAL assembly is already loaded. This may cause DLL conflicts."
            Write-Verbose -Message "  Loaded versions:"
            foreach ($asm in $loadedAssemblies) {
                Write-Verbose -Message ("  - {0} from {1}" -f $asm.GetName().Version, $asm.Location)
            }

            Write-Verbose -Message "  Recommendation: Restart PowerShell and import ZeroTrustAssessment first."
        }
        else {
            Write-Host -Object "`r`n"
            Write-Host -Object 'Asserting MSAL loading order for dependencies...' -ForegroundColor Green
            $helperPath = Join-Path -Path $PSScriptRoot -ChildPath "private\utility\Get-ModuleImportOrder.ps1" -Resolve -ErrorAction Stop
            . $helperPath
            Write-Verbose -Message ('Module with DLLs to load: {0}' -f (([Microsoft.PowerShell.Commands.ModuleSpecification[]]$moduleManifest.RequiredModules).Name -join ', '))
            # This method does not necessarily load the right dll (it ignores the load logic from the modules)
            $msalToLoadInOrder = Get-ModuleImportOrder -Name $allModuleDependencies.Name

            # Pre-load the highest available Microsoft.IdentityModel.Abstractions.dll.
            # Search only resolved MSAL directories and shallow well-known subdirs (bin, lib, net*)
            # to avoid a costly recursive scan across entire module trees at import time.
            $identityModelSearchDirs = [System.Collections.Generic.List[string]]::new()

            foreach ($msalModule in $msalToLoadInOrder) {
                if ($msalModule.DLLPath) {
                    $msalDir = Split-Path -Path $msalModule.DLLPath -Parent
                    if ($msalDir) { $identityModelSearchDirs.Add($msalDir) }
                }
            }

            foreach ($modSpec in $allModuleDependencies) {
                $candidateMod = Get-Module -Name $modSpec.Name -ListAvailable -ErrorAction SilentlyContinue |
                    Sort-Object Version -Descending | Select-Object -First 1
                if ($candidateMod) {
                    $identityModelSearchDirs.Add($candidateMod.ModuleBase)
                    foreach ($childDir in (Get-ChildItem -Path $candidateMod.ModuleBase -Directory -Force -ErrorAction SilentlyContinue)) {
                        if ($childDir.Name -in @('bin', 'lib') -or $childDir.Name -like 'net*') {
                            $identityModelSearchDirs.Add($childDir.FullName)
                        }
                    }
                }
            }

            $identityModelFiles = foreach ($searchDir in ($identityModelSearchDirs | Where-Object { $_ } | Sort-Object -Unique)) {
                if (Test-Path -Path $searchDir -PathType Container) {
                    Get-ChildItem -Path $searchDir `
                        -Filter 'Microsoft.IdentityModel.Abstractions.dll' `
                        -File -Force -ErrorAction SilentlyContinue
                }
            }
            $bestIdentityModel = $identityModelFiles | Where-Object { $_ } |
                Sort-Object {
                    # Use ProductVersion and strip any prerelease suffix (e.g. "8.1.0-preview.1" → "8.1.0")
                    $numericPart = if ($_.VersionInfo.ProductVersion -match '^(\d+(?:\.\d+){0,3})') { $Matches[1] } else { '0.0.0.0' }
                    try { [version]$numericPart } catch { [version]'0.0.0.0' }
                } -Descending |
                Select-Object -First 1

            if ($bestIdentityModel) {
                $alreadyLoadedIdentityModel = [System.AppDomain]::CurrentDomain.GetAssemblies() |
                    Where-Object { $_.GetName().Name -eq 'Microsoft.IdentityModel.Abstractions' }
                if (-not $alreadyLoadedIdentityModel) {
                    Write-Host -Object '    ✅ Loading Microsoft.IdentityModel.Abstractions.dll' -ForegroundColor Green
                    $null = [System.Reflection.Assembly]::LoadFrom($bestIdentityModel.FullName)
                }
                else {
                    Write-Verbose -Message ('Microsoft.IdentityModel.Abstractions v{0} already loaded, skipping pre-load.' -f ($alreadyLoadedIdentityModel | Select-Object -First 1).GetName().Version)
                }
            }

            $msalToLoadInOrder.ForEach{
                Write-Verbose -Message ('Loading MSAL v{0} for dependency {1} version {2}' -f $_.DLLVersion, $_.Name, $_.ModuleVersion)
                if ([System.AppDomain]::CurrentDomain.GetAssemblies().Where{$_.GetName().Name -eq 'Microsoft.Identity.Client'}) {
                    Write-Verbose -Message ("MSAL v{0} is already loaded, skipping." -f $_.DLLVersion)
                }
                else
                {
                    Write-Host -Object ('    ✅ Loading MSAL v{0} for dependency {1} version {2}' -f $_.DLLVersion, $_.Name, $_.ModuleVersion) -ForegroundColor Green
                    $null = [System.Reflection.Assembly]::LoadFrom($_.DLLPath)
                }

                # Load related MSAL broker/interop DLLs and Microsoft.IdentityModel.Abstractions (required by MSAL's WithLogging method)
                $msalDir = Split-Path -Path $_.DLLPath
                $relatedDllsToLoad = Get-ChildItem -Path $msalDir -File | Where-Object {
                    ($_.Name -like 'Microsoft.Identity.Client*.dll' -and $_.Name -ne 'Microsoft.Identity.Client.dll') -or
                    $_.Name -eq 'Microsoft.IdentityModel.Abstractions.dll'
                }
                foreach ($relatedDll in $relatedDllsToLoad)
                {
                    Write-Debug -Message ('Loading related MSAL/IdentityModel assembly {0}' -f $relatedDll.Name)
                    try
                    {
                        $null = [System.Reflection.Assembly]::LoadFrom($relatedDll.FullName)
                        Write-Host -Object ('    ✅ Loaded {0}' -f $relatedDll.Name) -ForegroundColor Green
                    }
                    catch
                    {
                        Write-Debug -Message ("Failed to load related assembly {0}: {1}" -f $relatedDll.FullName, $_)
                    }
                }
            }
        }
    }
    catch {
        Write-Warning -Message ("Initialize-Dependencies.ps1 failed: {0}" -f $_)
    }
}

Initialize-Dependencies @PSBoundParameters
