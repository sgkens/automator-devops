using module ../core/core.psm1
using module ../core/Test-GitHubReleaseVersion.psm1
using module ../core/Get-ReleaseNotes.psm1

#---UI ELEMENTS Shortened-------------
$interLogger = $global:__automator_devops.interLogger
$logname = 'release-stage-github'
#---UI ELEMENTS Shortened-------------

#---CONFIG----------------------------
$ModuleConfig = (Get-Content -Path ./build_config.json | ConvertFrom-Json).PSModule
$modulename = $ModuleConfig.modulename
$ModuleManifest = Test-ModuleManifest -Path "./dist/$modulename/$modulename.psd1"
$owner = if ($ModuleConfig.gitgroup) { $ModuleConfig.gitgroup } else { $ModuleConfig.gituser }
$repo = if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY } else { "$owner/$modulename" }
$prerelease = $ModuleManifest.PrivateData.PSData.Prerelease
$ModuleVersion = $ModuleManifest.Version.ToString()
$isPrerelease = -not [string]::IsNullOrWhiteSpace($prerelease)
if ($isPrerelease) { $ModuleVersion = "$ModuleVersion-$prerelease" }
$tagVersion = if ($env:GITHUB_REF_NAME) { $env:GITHUB_REF_NAME } else { "v$ModuleVersion" }
$token = if ($env:GITHUB_TOKEN) { $env:GITHUB_TOKEN } else { $env:GH_TOKEN }
if (-not $token) { throw 'GITHUB_TOKEN (or GH_TOKEN) is required to create a GitHub release.' }
#---CONFIG----------------------------

if (Test-GitHubReleaseVersion -reponame $repo -version $tagVersion) {
    $interLogger.invoke($logname, "Release {kv:version=$tagVersion} already exists for {kv:repo=$repo}. Skipping release creation.", $false, 'info')
    exit 0
}

$releaseNotes = ''
try {
    $releaseNotes = (Get-ReleaseNotes -NameSpace $owner -FeatureNotes -BreakingChanges -FeatureAdditions -Notes -FeatureUpdates -CommitLink -CommitLinkPrefix github -AheadOnly) -join "`n"
} catch {
    $interLogger.invoke($logname, "Get-ReleaseNotes fallback: {wrn:kv:error=$($_.Exception.Message)}", $false, 'warn')
}

if ([string]::IsNullOrWhiteSpace($releaseNotes)) {
    $releaseNotes = "Release $tagVersion of $modulename"
}

$headers = @{
    'Authorization' = "Bearer $token"
    'Accept' = 'application/vnd.github+json'
    'User-Agent' = 'automator-devops'
}

$payload = @{
    tag_name = $tagVersion
    name = "$modulename $tagVersion"
    body = $releaseNotes
    draft = $false
    prerelease = [bool]$isPrerelease
} | ConvertTo-Json -Depth 6

$interLogger.invoke($logname, "Creating GitHub release {kv:version=$tagVersion} for {kv:repo=$repo}", $false, 'info')
$release = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases" -Method Post -Headers $headers -ContentType 'application/json' -Body $payload -ErrorAction Stop
$interLogger.invoke($logname, "Created GitHub release {kv:url=$($release.html_url)}", $false, 'success')

$uploadBase = ($release.upload_url -replace '\{\?.*$', '')
$assetFiles = @(
    Get-ChildItem -Path './dist/psgal' -Filter '*.zip' -ErrorAction SilentlyContinue
    Get-ChildItem -Path './dist/nuget' -Filter '*.nupkg' -ErrorAction SilentlyContinue
    Get-ChildItem -Path './dist/choco' -Filter '*.nupkg' -ErrorAction SilentlyContinue
)

foreach ($asset in $assetFiles) {
    $assetName = [uri]::EscapeDataString($asset.Name)
    $uploadUri = "${uploadBase}?name=$assetName"
    $contentType = if ($asset.Extension -eq '.zip') { 'application/zip' } else { 'application/octet-stream' }
    $interLogger.invoke($logname, "Uploading release asset {kv:file=$($asset.Name)}", $false, 'info')
    $null = Invoke-RestMethod -Uri $uploadUri -Method Post -Headers $headers -InFile $asset.FullName -ContentType $contentType -ErrorAction Stop
}
