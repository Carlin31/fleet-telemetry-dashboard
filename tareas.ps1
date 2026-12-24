<#
  Equivalente del Makefile para Windows (no requiere make).

  Uso:
    .\tareas.ps1 up              # construye y levanta todo
    .\tareas.ps1 logs            # sigue los logs (Ctrl+C para salir)
    .\tareas.ps1 estado          # contenedores y URLs
    .\tareas.ps1 test            # pruebas de la API
    .\tareas.ps1 backup          # respaldo de la base en respaldos\
    .\tareas.ps1 down            # detiene todo
    .\tareas.ps1 up-osrm-local   # con OSRM propio (ver README)

  Si PowerShell bloquea el script:
    powershell -ExecutionPolicy Bypass -File .\tareas.ps1 up
#>
param(
    [Parameter(Position = 0)]
    [ValidateSet('up', 'up-osrm-local', 'down', 'logs', 'estado', 'test', 'backup')]
    [string]$Tarea = 'estado'
)

Set-Location $PSScriptRoot

function Read-EnvValue([string]$Nombre, [string]$PorDefecto) {
    if (-not (Test-Path .env)) { return $PorDefecto }
    $linea = Get-Content .env | Where-Object { $_ -match "^\s*$Nombre\s*=" } | Select-Object -First 1
    if ($null -eq $linea) { return $PorDefecto }
    return ($linea -split '=', 2)[1].Trim()
}

function Show-Urls {
    $web = Read-EnvValue 'WEB_PORT' '8088'
    $api = Read-EnvValue 'API_PORT' '8000'
    Write-Host ""
    Write-Host "Mapa: http://localhost:$web"
    Write-Host "API:  http://localhost:$api/docs"
    Write-Host "El primer arranque tarda 5-6 min en obtener las rutas; sigue el avance con: .\tareas.ps1 logs"
}

if ($Tarea -ne 'estado' -and -not (Test-Path .env)) {
    Write-Host "Falta el archivo .env. Crealo con:" -ForegroundColor Yellow
    Write-Host "  Copy-Item .env.example .env" -ForegroundColor Yellow
    Write-Host "y cambia POSTGRES_PASSWORD antes de continuar." -ForegroundColor Yellow
    exit 1
}

docker info *> $null
if (-not $?) {
    Write-Host "Docker no responde. Abre Docker Desktop y vuelve a intentar." -ForegroundColor Red
    exit 1
}

switch ($Tarea) {
    'up' {
        docker compose up -d --build
        if ($?) { Show-Urls }
    }
    'up-osrm-local' {
        docker compose --profile osrm-local up -d --build
        if ($?) { Show-Urls }
    }
    'down'   { docker compose --profile osrm-local down }
    'logs'   { docker compose logs -f --tail=100 }
    'estado' {
        docker compose ps
        Show-Urls
    }
    'test'   { docker compose run --rm --no-deps api pytest -q }
    'backup' {
        # Usa el bash de Git para Windows (no el de WSL, que no ve las rutas de Windows igual)
        $bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
        if (-not (Test-Path $bash)) {
            Write-Host "No se encontro Git Bash en $bash" -ForegroundColor Red
            exit 1
        }
        & $bash ops/scripts/respaldo_db.sh
    }
}
exit $LASTEXITCODE
