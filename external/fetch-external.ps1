<#
.SYNOPSIS
    Resolve versoes e baixa dependencias externas para .cache.

.DESCRIPTION
    -ResolvePins consulta a API do GitHub, descobre a branch padrao de cada
    repositorio, captura o SHA do ultimo commit e grava em manifest.lock.json.
    Nunca altera manifest.json.

    Sem -ResolvePins, baixa usando o lock e ignora dependencias com
    deploy.mode = 'manual' ou licenca nao permissiva.

    ASCII puro. O PowerShell 5.1 le .ps1 sem BOM na code page ANSI do
    sistema; qualquer caractere multi-byte quebra o parser.

.EXAMPLE
    .\fetch-external.ps1 -ResolvePins
    .\fetch-external.ps1
    .\fetch-external.ps1 -Force
#>
[CmdletBinding()]
param(
    [string] $ManifestPath = (Join-Path $PSScriptRoot 'manifest.json'),
    [switch] $ResolvePins,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'

function Write-JsonNoBom {
    param([string] $Path, $Object)
    $json = $Object | ConvertTo-Json -Depth 12
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $json, $utf8)
}

function Get-OwnerRepo {
    param([string] $Origin)
    if ($Origin -notmatch '^https://github\.com/([^/]+)/([^/]+?)/?$') { return $null }
    return "$($Matches[1])/$($Matches[2])"
}

if ($PSVersionTable.PSVersion.Major -lt 5) {
    throw "Requer PowerShell 5.1 ou superior."
}

$manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$lockPath = Join-Path (Split-Path -Parent $ManifestPath) ([string]$manifest.lockFile)
$cacheRoot = Join-Path (Split-Path -Parent $ManifestPath) ([string]$manifest.policy.cacheDir)

$headers = @{
    'User-Agent' = 'mssqlserver-solution-explorer'
    'Accept'     = 'application/vnd.github+json'
}

# ---------------------------------------------------------------------------
# Etapa 1 - resolver pins
# ---------------------------------------------------------------------------

if ($ResolvePins) {

    Write-Host "Resolvendo versoes via API do GitHub..." -ForegroundColor Cyan
    $lockDeps = New-Object System.Collections.ArrayList

    foreach ($dep in $manifest.dependencies) {

        if ([string]$dep.deploy.mode -eq 'manual') {
            Write-Host "[SKIP] $($dep.id) - instalacao manual" -ForegroundColor DarkGray
            continue
        }

        $ownerRepo = Get-OwnerRepo -Origin ([string]$dep.origin)
        if (-not $ownerRepo) {
            Write-Host "[SKIP] $($dep.id) - origem nao e repositorio GitHub" -ForegroundColor DarkGray
            continue
        }

        try {
            $repoInfo = Invoke-RestMethod -Uri "https://api.github.com/repos/$ownerRepo" -Headers $headers

            $branch = if ([string]::IsNullOrWhiteSpace([string]$dep.branch)) {
                [string]$repoInfo.default_branch
            } else {
                [string]$dep.branch
            }

            $commit = Invoke-RestMethod -Uri "https://api.github.com/repos/$ownerRepo/commits/$branch" -Headers $headers

            [void]$lockDeps.Add([pscustomobject]@{
                id         = [string]$dep.id
                branch     = $branch
                commit     = [string]$commit.sha
                resolvedAt = (Get-Date).ToString('yyyy-MM-dd')
            })

            Write-Host "[PIN] $($dep.id) -> $branch @ $($commit.sha.Substring(0,8))" -ForegroundColor Green
        }
        catch {
            Write-Host "[ERRO] $($dep.id) - $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    $lock = [pscustomobject]@{
        lockVersion  = 1
        resolvedAt   = (Get-Date).ToString('yyyy-MM-dd')
        dependencies = @($lockDeps)
    }

    Write-JsonNoBom -Path $lockPath -Object $lock

    Write-Host ""
    Write-Host "Lock gravado: $lockPath" -ForegroundColor Cyan
    Write-Host "Proximo passo: .\fetch-external.ps1"
    return
}

# ---------------------------------------------------------------------------
# Etapa 2 - baixar
# ---------------------------------------------------------------------------

if (-not (Test-Path -LiteralPath $lockPath)) {
    throw "Lock nao encontrado: $lockPath . Rode .\fetch-external.ps1 -ResolvePins primeiro."
}

$lock = Get-Content -LiteralPath $lockPath -Raw -Encoding UTF8 | ConvertFrom-Json

if (-not (Test-Path -LiteralPath $cacheRoot)) {
    New-Item -ItemType Directory -Path $cacheRoot -Force | Out-Null
}

$allowed = @($manifest.policy.allowedRedistribution)
$fetched = 0
$skipped = New-Object System.Collections.ArrayList

foreach ($dep in $manifest.dependencies) {

    $id = [string]$dep.id
    $mode = [string]$dep.deploy.mode

    if ($mode -eq 'manual') {
        [void]$skipped.Add("$id - manual: $($dep.notes)")
        continue
    }

    if ($allowed -notcontains [string]$dep.license.redistribution) {
        [void]$skipped.Add("$id - licenca $($dep.license.spdx) ($($dep.license.redistribution))")
        continue
    }

    $lockDep = $lock.dependencies | Where-Object { $_.id -eq $id } | Select-Object -First 1
    if (-not $lockDep) {
        [void]$skipped.Add("$id - ausente no lock. Rode -ResolvePins")
        continue
    }

    $dir = Join-Path $cacheRoot $id
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    foreach ($asset in @($dep.assets)) {

        if ([string]::IsNullOrWhiteSpace([string]$asset)) { continue }

        $url = "$($dep.origin)/raw/$($lockDep.commit)/$asset"
        $out = Join-Path $dir $asset

        if ((Test-Path -LiteralPath $out) -and (-not $Force)) {
            Write-Host "[SKIP] $id/$asset ja existe" -ForegroundColor DarkGray
            continue
        }

        try {
            Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing
            $kb = [math]::Round((Get-Item -LiteralPath $out).Length / 1KB, 1)
            Write-Host "[OK]   $id/$asset ($kb KB)" -ForegroundColor Green
            $fetched++
        }
        catch {
            Write-Host "[ERRO] $id/$asset - $($_.Exception.Message)" -ForegroundColor Red
        }
    }
}

Write-Host ""
Write-Host "Baixados: $fetched"
Write-Host "Cache:    $cacheRoot"

if ($skipped.Count -gt 0) {
    Write-Host "Ignorados: $($skipped.Count)" -ForegroundColor Yellow
    foreach ($s in $skipped) { Write-Host "  $s" -ForegroundColor Yellow }
    Write-Host ""
    Write-Host "Instalacao manual."
}

Write-Host ""
Write-Host "Proximo passo: solution enjoy."
