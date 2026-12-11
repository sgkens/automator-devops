using module ../core/Get-ConventionalCommitVersion.psm1
using module ../core/Get-GitAutoVersion.psm1
using module ../core/core.psm1

#---UI ELEMENTS Shortened-------------
$interLogger = $global:__automator_devops.interLogger
$kv          = $global:__automator_devops.kvinc
#---UI ELEMENTS Shortened-------------

#---CONFIG----------------------------
$ModuleConfig            = (Get-Content -Path ./build_config.json | ConvertFrom-Json).PSModule
[string]$ModuleName      = $ModuleConfig.moduleName
[string[]]$ModuleFiles   = $ModuleConfig.ModuleFiles
[string[]]$ModuleFolders = $ModuleConfig.ModuleFolders
[string[]]$ModuleExclude = $ModuleConfig.ModuleExclude
$source                  = $ModuleConfig.phwriter_source
$phwriter                = $ModuleConfig.phwriter
$logname                 = "build-stage"
#---CONFIG----------------------------

[string]$VersioningStyle = "gitauto"
if ($ModuleConfig.versioning -eq "conventional") {
    $VersioningStyle = "conventional"
}

if ($VersioningStyle -eq "conventional") {
    $AutoVersion = (Get-ConventionalCommitVersion).Version
} else {
    $AutoVersion = (Get-GitAutoVersion).Version
}

$interLogger.invoke($logname, "Starting module build for {kv:module=$ModuleName}", $false, 'info')
$interLogger.invoke($logname, 'Creating distribution directories', $false, 'info')

if((Test-Path -Path './phwriter-metadata.ps1') -and $phwriter) {
    $interlogger.invoke($logname, "Generating PHWriter help metadata for {kv:module=$modulename}", $false, 'info')

    # ps1 script to generate phwriter metadata for cmdlets
    # exports will be stored in json, phwriter cant load help data from json Using
    # output file will be store per cmdlet to limit the size of the import time.

    # Each object represents a cmdlet's help metadata which is then looped below and exported
    # as cmdlet_<cmdletname>.json in the ./libs/help_data/ folder

    # Create help_data folder if it doest exists
    if (!(test-path ./libs/help_metadata) -and $phwriter) {
        New-Item -Path ./libs/help_metadata -ItemType Directory
    }

    # Load hashtable data from .ps1 meta file
    . './phwriter-metadata.ps1'

    foreach ($helpdata in $phwriter_metadata_array) {
        $cmdlet_name = $helpdata.CommandInfo.cmdlet
        # Add Module Name
        $helpdata.name = $modulename
        # Add version to each cmdlet propery
        $helpdata.version = $AutoVersion
        # Add Padding to each cmdlet propery
        $helpdata.padding = 1
        # Add indenting to each cmdlet propery
        $helpdata.indent = 1
        # Add source to each cmdlet propery
        $helpdata.CommandInfo.source = $source

        $json_output_path = [System.IO.Path]::Join('./', 'libs', 'help_metadata', "$($cmdlet_name.tolower())_phwriter_metadata.json")

        #$json_output_path = "./libs/help_metadata/$($cmdlet_name.tolower())_phwriter_metadata.json"
        $helpdata  | ConvertTo-Json -Depth 5 | Out-File -FilePath $json_output_path -Force -Encoding UTF8
        $interlogger.invoke('metadata', "Generated help metadata for {kv:cmdlet=$cmdlet_name} {kv:path=$json_output_path}", $true, 'success')
    }

} else {
    $interLogger.invoke($logname, "PHWriter metadata file was not found {wrn:kv:path=./phwriter-metadata.ps1}", $false, 'warn')
}

# Create dist folder
if (!(Test-Path -Path ./dist)){
    New-Item -Path './dist' -ItemType Directory
}

# for build output
if (!(Test-Path -path "./dist/nuget")) { mkdir "./dist/nuget" }
if (!(Test-Path -path "./dist/choco")) { mkdir "./dist/choco" }
if (!(Test-Path -path "./dist/psgal")) { mkdir "./dist/psgal" }

# for csverify
if (!(Test-Path -Path "./dist/$moduleName/tools")) {
    New-Item -Path "./dist/$moduleName/tools" -ItemType Directory
}

$interLogger.invoke($logname, "Copying module files to the distribution directory {inf:kv:source=PSMPacker}", $false, 'info')

# Copy module files to dist for packaging
[string]$SourcePath = "./"
if (Test-Path "./src/$ModuleName/$ModuleName.psd1") {
    $SourcePath = "./src/$ModuleName"
}

Build-Module -SourcePath $SourcePath `
             -DestinationPath './dist' `
             -Name $ModuleName `
             -IncrementVersion None `
             -FilesToCopy $ModuleFiles `
             -FoldersToCopy $ModuleFolders `
             -ExcludedFiles $ModuleExclude `
             -Manifest `
             -Version $AutoVersion
            #  -Dependencies @(@{type="module";name="quicklog";version="1.2.3"})

# Copy LICENSE and README.md if they exist in the root but not in SourcePath
if ($SourcePath -ne "./") {
    if (Test-Path "./LICENSE" -and -not (Test-Path "$SourcePath/LICENSE")) {
        Copy-Item -Path "./LICENSE" -Destination "./dist/$ModuleName/LICENSE" -Force
    }
    if (Test-Path "./README.md" -and -not (Test-Path "$SourcePath/README.md")) {
        Copy-Item -Path "./README.md" -Destination "./dist/$ModuleName/README.md" -Force
    }
}

# copy LICENCE to tools/LICENSE.txt
if (Test-Path -Path "./dist/$ModuleName/LICENSE") {
    New-Item -ItemType File -Path "./dist/$ModuleName/tools/LICENSE.txt"
    Get-Content -Path "./dist/$ModuleName/LICENSE" | Out-File "./dist/$ModuleName/tools/LICENSE.txt"
   # Copy-Item -Path "./dist/$ModuleName/LICENSE" -Destination "./dist/$ModuleName/tools/LICENSE.txt" -Force
    $interLogger.invoke($logname, 'Copied the license for Chocolatey package compliance {kv:path=tools/LICENSE.txt}', $false, 'info')
}


#!FIX: rename README.md to readme.md as nuget is case sensitive
if (Test-Path -Path "./dist/$ModuleName/README.md") {
    Rename-Item -Path "./dist/$ModuleName/README.md" -NewName "readme.md" -Force
    $interLogger.invoke($logname, 'Renamed README.md for NuGet package compliance {kv:file=readme.md}', $false, 'info')
}

# Create ENV as Choco image does not support powershell execution
# Set the choco package name as a ENV and use choco push
# Name will be pulled by the gitlab ci script and use to rename the choco package after choco pack
if((Test-ModuleManifest -path "./dist/$ModuleName/$ModuleName.psd1")) {
    $interLogger.invoke($logname, "Module manifest found at ./dist/$ModuleName/$ModuleName.psd1", $false, 'info')
} else {
    $interLogger.invoke($logname, "Module manifest not found at ./dist/$ModuleName/$ModuleName.psd1", $false, 'error')
    exit 1

}
$ModuleManifest          = Test-ModuleManifest -path "./dist/$ModuleName/$ModuleName.psd1"
[string]$prerelease      = $ModuleManifest.PrivateData.PSData.Prerelease
[string]$moduleversion   = $ModuleManifest.Version.ToString()

if (!$prerelease -or $prerelease.Length -eq 0) { $moduleversion = $moduleversion }
else { $moduleversion = "$moduleversion-$prerelease" }

$interLogger.invoke($logname, "Module version is {kv:version=$moduleversion}", $false, 'info')
$interLogger.invoke($logname, "Generating build environment file {kv:path=./build.env}", $false, 'info')

New-Item -Type File -Path "build.env" -Force -Value $null

$BuildEnvContent = @(
    "CHOCO_NUPKG_PACKAGE_NAME=$ModuleName.$moduleversion.nupkg",
    "PSGAL_NUPKG_PACKAGE_NAME=$ModuleName.$moduleversion-psgal.nupkg",
    "GITLAB_NUPKG_PACKAGE_NAME=$ModuleName.$moduleversion.nupkg",
    "BUILD_PACKAGE_VERSION=$moduleversion",
    "BUILD_PACKAGE_NAME=$ModuleName"
)

# Echo out build env
$kv.invoke("CHOCO_NUPKG_PACKAGE_NAME", "$ModuleName.$moduleversion-choco.nupkg")
$kv.invoke("PSGAL_NUPKG_PACKAGE_NAME", "$ModuleName.$moduleversion-psgal.nupkg")
$kv.invoke("GITLAB_NUPKG_PACKAGE_NAME", "$ModuleName.$moduleversion.nupkg")
$kv.invoke("BUILD_PACKAGE_VERSION", "$moduleversion")
$kv.invoke("BUILD_PACKAGE_NAME", "$ModuleName")

Set-Content -Path "build.env" -Value $BuildEnvContent -Force -Encoding UTF8

# NOTE: This is a note

# Run CsVerify generate Verifications.txt for choco and for package verification.
$interLogger.invoke($logname, "Running CsVerify to generate verification files", $false, 'info')

# Set-Location "./dist/$ModuleName"
# Dist path

$distPath = Get-ItemProperty -Path ([system.io.path]::Combine((Get-Location).Path, "dist", $ModuleName))
$distPath_tools = [system.io.path]::Combine($distPath.FullName, "tools")
if (!(Test-Path -Path $distPath_tools)) {
    New-Item -Path $distPath_tools -ItemType Directory -Force | Out-Null
}

New-VerificationFile -RootPath "$($distPath.FullName)" -OutputPath "$distPath_tools" | Format-Table

$interLogger.invoke($logname, 'CsVerify generated the verification files', $false, 'success')

# Test Verifications.txt
$interLogger.invoke($logname, "Testing verification files", $false, 'info')
Test-Verification -Path "$($distPath.FullName)" | Format-Table
$interLogger.invoke($logname, 'Verification files passed validation', $false, 'success')

if ($IsLinux) {
    $uid = (& id -u 2>$null)
    if ($uid -eq '0') {
        $owner = (& stat -c '%u:%g' . 2>$null)
        if ($owner) {
            & chown -R $owner ./dist ./build.env 2>$null
        }
    }
    & chmod -R a+rX,u+w,g+w ./dist 2>$null
}
