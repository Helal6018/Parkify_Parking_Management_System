# Parkify one-command setup (Windows PowerShell)
#   powershell -ExecutionPolicy Bypass -File setup.ps1
# Creates/resets the database, installs Python packages, and starts the app.
param(
    [string]$PgBin = "C:\Program Files\PostgreSQL\18\bin",
    [string]$PgUser = "postgres",
    [switch]$NoRun
)
$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$envFile = Join-Path $root "app\.env"

if (-not (Test-Path $envFile)) {
    $pw = Read-Host "PostgreSQL password for user '$PgUser'"
    (Get-Content (Join-Path $root "app\.env.example")) `
        -replace '^PGPASSWORD=.*', "PGPASSWORD=$pw" `
        -replace '^PGUSER=.*', "PGUSER=$PgUser" `
        -replace '^SECRET_KEY=.*', "SECRET_KEY=$([guid]::NewGuid())" |
        Set-Content $envFile -Encoding ascii
}
$env:PGPASSWORD = ((Get-Content $envFile) -match '^PGPASSWORD=' -replace '^PGPASSWORD=', '')
$env:PGCLIENTENCODING = "UTF8"

Write-Host "Creating database..." -ForegroundColor Cyan
Push-Location (Join-Path $root "database")
& "$PgBin\psql.exe" -U $PgUser -h localhost -q -o NUL -f run_all.sql
if ($LASTEXITCODE -ne 0) { Pop-Location; throw "Database setup failed" }
Write-Host "Running database tests..." -ForegroundColor Cyan
$testOut = & "$PgBin\psql.exe" -U $PgUser -h localhost -d parkify -q -t -f 06_tests.sql
Write-Host (($testOut | Where-Object { $_ -match "tests passed" }) -join "").Trim()
Pop-Location

Write-Host "Installing Python packages..." -ForegroundColor Cyan
# pip prints notices on stderr, which "Stop" would treat as a failure
$ErrorActionPreference = "Continue"
python -m pip install -q --disable-pip-version-check -r (Join-Path $root "app\requirements.txt") 2>$null
$ErrorActionPreference = "Stop"

if (-not $NoRun) {
    Write-Host "Starting Parkify at http://127.0.0.1:5000  (Ctrl+C to stop)" -ForegroundColor Green
    Push-Location (Join-Path $root "app")
    python app.py
    Pop-Location
}
