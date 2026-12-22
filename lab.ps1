<#
 .SYNOPSIS
    Home Lab SOC - one-command launcher for the Wazuh lab.
 .DESCRIPTION
    Manages the full lifecycle of the Home Lab SOC:
      up      - generate certs (first run), start SIEM, build & start endpoints
      down    - stop & remove all containers (keeps volumes + certs)
    reset   - remove everything including volumes (clean slate)
      status  - show container health + enrolled agents
      attack  - run the SSH brute-force + port-scan from endpoint-2
      logs    - tail the manager + endpoint logs
    Run from the project root:  .\lab.ps1 <action>
#>
param(
    [Parameter(Position=0)]
    [ValidateSet('up','down','reset','status','attack','logs')]
    [string]$Action = 'up'
)

$ErrorActionPreference = 'Continue'
$ROOT = $PSScriptRoot
$SOC  = Join-Path $ROOT 'docker-compose.yml'
$EP   = Join-Path (Join-Path $ROOT 'endpoints') 'docker-compose.yml'
$CERTS = Join-Path (Join-Path $ROOT 'config') 'wazuh_indexer_ssl_certs'
$MANAGER = 'homelabsoc-wazuh.manager-1'

function Test-Docker {
    try { docker info > $null 2>&1 } catch { Write-Error "Docker Desktop is not running. Start it first." }
}

function Invoke-DC([string]$File, [string]$ComposeArgs) {
    Write-Host "`n>>> docker compose -f $File $ComposeArgs" -ForegroundColor Cyan
    docker compose -f $File ($ComposeArgs -split ' ')
}

function Remove-StaleAgents {
    Write-Host "`n>>> Clearing stale agent entries on the manager (re-enrollment)" -ForegroundColor Cyan
    $ids = docker exec $MANAGER /var/ossec/bin/manage_agents -l 2>$null |
        Select-String 'ID:\s*(\d+)' | ForEach-Object { $_.Matches.Groups[1].Value }
    if (-not $ids) { Write-Host "  (no agents to remove)"; return }
    foreach ($id in $ids) {
        Write-Host "  removing agent $id"
        # manage_agents -r is interactive; feed the prompt via printf
        docker exec $MANAGER sh -c "printf 'y\n' | /var/ossec/bin/manage_agents -r $id >/dev/null 2>&1"
    }
    Start-Sleep -Seconds 3
}

function Wait-ForManager {
    Write-Host "`n>>> Waiting for the manager API to respond..." -ForegroundColor Cyan
    for ($i = 0; $i -lt 30; $i++) {
        $code = docker exec $MANAGER sh -c "curl -sk -o /dev/null -w '%{http_code}' https://localhost:55000 2>/dev/null" 2>$null
        if ($code -eq '401') { Write-Host "  manager API up."; return $true }
        Start-Sleep -Seconds 5
    }
    Write-Warning "Manager API did not respond in time (continuing anyway)."
    return $false
}

switch ($Action) {
    'up' {
        Test-Docker
        if (-not (Test-Path (Join-Path $ROOT '.env'))) { Write-Host 'No .env file. Run .\setup-secrets.ps1 first.' -ForegroundColor Red; exit 1 }
        # 1. Certs (only if missing)
        if (-not (Test-Path (Join-Path $CERTS 'admin.pem'))) {
            Write-Host "`n>>> Generating indexer certs (first run)" -ForegroundColor Cyan
            docker compose -f (Join-Path $ROOT 'generate-indexer-certs.yml') run --rm generator
        } else {
            Write-Host "`n>>> Certs already present, skipping generation." -ForegroundColor Cyan
        }
        # 2. SIEM stack
        Invoke-DC $SOC 'up -d'
        # 3. Endpoints
        Invoke-DC $EP 'up -d --build'
        Wait-ForManager
        # 4. Re-enroll (clear stale agents created by a previous run)
        Remove-StaleAgents
        # 5. Restart endpoints so they pick up fresh enrollment
        Write-Host "`n>>> Restarting endpoints to enroll cleanly" -ForegroundColor Cyan
        docker compose -f $EP restart
        Start-Sleep -Seconds 20
        Write-Host "`n>>> Lab is up. Dashboard: https://localhost:443  (user: admin, password: INDEXER_PASSWORD in .env)" -ForegroundColor Green
        Write-Host ">>> Next: .\lab.ps1 attack   (to generate attacks and trigger alerts)" -ForegroundColor Green
    }
    'down' {
        Write-Host "`n>>> Stopping all containers (keeping volumes + certs)" -ForegroundColor Cyan
        Invoke-DC $EP 'down'
        Invoke-DC $SOC 'down'
        Write-Host "Done." -ForegroundColor Green
    }
    'reset' {
        Write-Host "`n>>> FULL RESET: removing containers + volumes (certs kept)" -ForegroundColor Yellow
        Invoke-DC $EP 'down -v'
        Invoke-DC $SOC 'down -v'
        Write-Host "Reset complete. Re-run '.\lab.ps1 up' to rebuild from scratch." -ForegroundColor Green
    }
    'status' {
        docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" 2>$null |
            Where-Object { $_ -match 'endpoint|wazuh|manager|indexer|dashboard' }
        Write-Host "`n>>> Enrolled agents:" -ForegroundColor Cyan
        docker exec $MANAGER /var/ossec/bin/manage_agents -l 2>$null
    }
    'attack' {
        Write-Host "`n>>> Copying attack scripts to endpoint-2 and running them" -ForegroundColor Cyan
        docker cp (Join-Path (Join-Path $ROOT 'attacks') 'brute-force-ssh.sh') endpoint-2:/tmp/ 2>$null
        docker cp (Join-Path (Join-Path $ROOT 'attacks') 'port-scan.sh') endpoint-2:/tmp/ 2>$null
        # docker cp prints a success notice on stderr; ignore it
        docker exec endpoint-2 sh -c "TARGET=endpoint-1 USER=root /tmp/brute-force-ssh.sh >/dev/null 2>&1; echo '[+] root brute-force done'"
        docker exec endpoint-2 sh -c "TARGET=endpoint-1 USER=socuser /tmp/brute-force-ssh.sh >/dev/null 2>&1; echo '[+] socuser brute-force done'"
        docker exec endpoint-2 sh -c "TARGET=endpoint-1 /tmp/port-scan.sh >/dev/null 2>&1; echo '[+] port scan done'"
        Write-Host "`n>>> Attacks sent. Check the dashboard or run: .\lab.ps1 status" -ForegroundColor Green
        Write-Host ">>> Verify alerts: filter 'rule.id: (100001 or 100002 or 100003 or 100004 or 100005)' in Discover." -ForegroundColor Green
    }
    'logs' {
        Write-Host "Tailing manager + endpoint-1 logs (Ctrl+C to stop)..." -ForegroundColor Cyan
        docker logs -f $MANAGER endpoint-1
    }
}
