[CmdletBinding()]
param(
    [ValidateSet('x64', 'arm64')]
    [string[]] $Architecture = @('x64', 'arm64')
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -LiteralPath (Join-Path $root 'VERSION') -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?$') {
    throw "VERSION must contain an application version such as 0.1.0."
}

$project = Join-Path $root 'windows/Snapline.Windows/Snapline.Windows.csproj'
$notes = Join-Path $root 'windows/RELEASE_NOTES.md'
$dist = Join-Path $root 'dist'
$stageParent = Join-Path $root '.build/windows-release'
$stage = Join-Path $stageParent ([guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage, $dist -Force | Out-Null
try {
    foreach ($arch in ($Architecture | Select-Object -Unique)) {
        $name = "Snapline-$version-Windows-$arch"
        $publish = Join-Path $stage $name
        $archive = Join-Path $stage "$name.zip"
        dotnet publish $project --configuration Release --runtime "win-$arch" --self-contained true --output $publish "-p:Version=$version" "-p:DebugType=None"
        if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed for win-$arch (exit code $LASTEXITCODE)." }
        Copy-Item -LiteralPath $notes -Destination (Join-Path $publish 'Read Me.md')
        Compress-Archive -LiteralPath $publish -DestinationPath $archive -CompressionLevel Optimal
        $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
        Set-Content -LiteralPath (Join-Path $stage "$name.sha256") -Value "$hash  $name.zip" -Encoding ASCII
    }

    Get-ChildItem -LiteralPath $stage -File | ForEach-Object {
        Move-Item -LiteralPath $_.FullName -Destination (Join-Path $dist $_.Name) -Force
    }
    Write-Output "Windows packages are ready in $dist"
}
finally {
    $resolvedStage = (Resolve-Path -LiteralPath $stage).ProviderPath
    $resolvedParent = (Resolve-Path -LiteralPath $stageParent).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolvedStage) -eq $resolvedParent) {
        Remove-Item -LiteralPath $resolvedStage -Recurse -Force
    }
}
