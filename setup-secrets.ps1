# Creates new random secrets for the lab. Run once from the project root.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$envFile = Join-Path $root '.env'
if (Test-Path $envFile) { Write-Host '.env already exists. Delete it first to make new secrets.'; exit 1 }

function New-Password {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789'
    $bytes = New-Object byte[] 24
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $body = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
    return "Aa7.$body"
}

function Get-Hash([string]$Password) {
    $out = docker run --rm wazuh/wazuh-indexer:4.7.5 bash /usr/share/wazuh-indexer/plugins/opensearch-security/tools/hash.sh -p $Password
    $hash = $out | Where-Object { $_ -match '^\$2[aby]\$' } | Select-Object -Last 1
    if (-not $hash) { throw "Could not create a password hash. Is Docker running? Output: $out" }
    return $hash.Trim()
}

function Write-FromTemplate([string]$Path, [hashtable]$Values) {
    $text = [IO.File]::ReadAllText("$Path.example")
    foreach ($key in $Values.Keys) { $text = $text.Replace($key, $Values[$key]) }
    [IO.File]::WriteAllText($Path, $text)
}

$indexer = New-Password
$api = New-Password
$dashboard = New-Password

Write-Host 'Creating password hashes (the first run downloads the indexer image)...'
Write-FromTemplate (Join-Path $root 'config\wazuh_indexer\internal_users.yml') @{ '__ADMIN_HASH__' = (Get-Hash $indexer); '__DASHBOARD_HASH__' = (Get-Hash $dashboard) }
Write-FromTemplate (Join-Path $root 'config\wazuh_dashboard\wazuh.yml') @{ '__API_PASSWORD__' = $api }
[IO.File]::WriteAllText($envFile, "INDEXER_PASSWORD=$indexer`nAPI_PASSWORD=$api`nDASHBOARD_PASSWORD=$dashboard`n")
Write-Host 'Done. Your dashboard password is INDEXER_PASSWORD in .env'
