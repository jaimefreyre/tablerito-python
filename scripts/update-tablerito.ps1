[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ProjectDirectory,
    [string]$DockerExe = 'docker.exe',
    [string]$GitExe = 'git.exe',
    [string]$StateDirectory = (Join-Path $env:LOCALAPPDATA 'TableritoDeploy')
)

$ErrorActionPreference = 'Stop'
$repository = 'https://github.com/jaimefreyre/tablerito-python.git'
$imageName = 'ghcr.io/jaimefreyre/tablerito-python'
$digestPattern = '^' + [regex]::Escape($imageName) + '@sha256:[a-f0-9]{64}$'
$env:GIT_TERMINAL_PROMPT = '0'
$env:GCM_INTERACTIVE = 'never'
if ([IO.Path]::IsPathRooted($DockerExe)) {
    $env:Path = "$(Split-Path -Parent $DockerExe);$env:Path"
}
New-Item -ItemType Directory -Path $StateDirectory -Force | Out-Null
$logPath = Join-Path $StateDirectory 'update.log'
$rejectedPath = Join-Path $StateDirectory 'rejected-image.txt'
$envPath = Join-Path $ProjectDirectory '.env'

function Write-DeployLog {
    param([string]$Message)
    if ((Test-Path -LiteralPath $logPath) -and (Get-Item -LiteralPath $logPath).Length -gt 1MB) {
        Move-Item -LiteralPath $logPath -Destination "$logPath.1" -Force
    }
    $line = '{0:yyyy-MM-dd HH:mm:ss zzz} {1}' -f (Get-Date), $Message
    [IO.File]::AppendAllText($logPath, $line + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
    Write-Host $line
}

function Invoke-CommandResult {
    param([string]$Program, [string[]]$CommandArguments)
    $ErrorActionPreference = 'Continue'
    $PSNativeCommandUseErrorActionPreference = $false
    $output = & $Program @CommandArguments 2>&1
    [pscustomobject]@{Code = $LASTEXITCODE; Text = ($output | Out-String).Trim()}
}

function Invoke-Docker {
    param([string[]]$DockerArguments)
    Invoke-CommandResult $DockerExe (@('--context', 'desktop-linux') + $DockerArguments)
}

function Get-MainCommit {
    $result = Invoke-CommandResult $GitExe @('-c', 'credential.interactive=never', 'ls-remote', '--exit-code', $repository, 'refs/heads/main')
    if ($result.Code -ne 0 -or $result.Text -notmatch '^([a-f0-9]{40})\s+refs/heads/main$') {
        throw 'No se pudo consultar main. Comprueba la conexión y la sesión de GitHub en Git Credential Manager.'
    }
    $Matches[1]
}

function Start-TableritoImage {
    param([string]$Reference)
    $env:TABLERITO_IMAGE = $Reference
    $env:TABLERITO_PORT = '8080'
    $run = Invoke-Docker @('compose', 'up', '-d', '--no-deps', '--no-build', '--pull', 'never', '--wait', '--wait-timeout', '60', 'tablerito')
    if ($run.Code -ne 0) { throw "Compose no pudo arrancar $Reference. $($run.Text)" }
    $health = Invoke-RestMethod -Uri 'http://127.0.0.1:8080/healthz' -TimeoutSec 10
    $board = Invoke-WebRequest -Uri 'http://127.0.0.1:8080/' -UseBasicParsing -TimeoutSec 10
    if ($health.status -ne 'ok' -or $board.StatusCode -ne 200 -or $board.Content -notmatch 'Curso Cloud-Native') {
        throw 'Falló la comprobación HTTP del tablero.'
    }
}

function Save-ImageReference {
    param([string]$Reference)
    $original = [IO.File]::ReadAllText($envPath)
    $setting = [regex]'(?m)^TABLERITO_IMAGE=[^\r\n]*'
    if ($setting.Matches($original).Count -ne 1) { throw 'Se esperaba una línea TABLERITO_IMAGE en .env.' }
    $updated = $setting.Replace($original, "TABLERITO_IMAGE=$Reference", 1)
    if ($updated -ceq $original) { return }
    $suffix = [guid]::NewGuid().ToString('N')
    $tempPath = "$envPath.deploy-$suffix"
    $backupPath = "$envPath.backup-$suffix"
    try {
        [IO.File]::WriteAllText($tempPath, $updated, [Text.UTF8Encoding]::new($false))
        [IO.File]::Replace($tempPath, $envPath, $backupPath)
    } finally {
        foreach ($path in @($tempPath, $backupPath)) {
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
        }
    }
}

Push-Location -LiteralPath $ProjectDirectory
try {
    $config = [IO.File]::ReadAllText($envPath)
    $configMatch = [regex]::Matches($config, '(?m)^TABLERITO_IMAGE=([^\r\n]+)')
    if ($configMatch.Count -ne 1 -or $configMatch[0].Groups[1].Value -notmatch $digestPattern) {
        throw '.env debe contener un TABLERITO_IMAGE de este paquete fijado por digest.'
    }
    $configuredImage = $configMatch[0].Groups[1].Value
    $env:TABLERITO_IMAGE = $configuredImage
    $env:TABLERITO_PORT = '8080'
    $container = Invoke-Docker @('compose', 'ps', '-q', 'tablerito')
    if ($container.Code -ne 0) { throw "Docker Desktop no está disponible. $($container.Text)" }
    $previousImage = $configuredImage
    if ($container.Text) {
        $running = Invoke-Docker @('inspect', '--format', '{{.Config.Image}}', $container.Text)
        if ($running.Code -ne 0 -or $running.Text -notmatch $digestPattern) {
            throw 'El contenedor en ejecución no pertenece al paquete de GHCR esperado.'
        }
        $previousImage = $running.Text
    }

    $commit = Get-MainCommit
    $commitTag = "${imageName}:sha-$commit"
    $manifest = Invoke-Docker @('buildx', 'imagetools', 'inspect', $commitTag, '--format', '{{.Manifest.Digest}}')
    if ($manifest.Code -ne 0) {
        if ($manifest.Text -match '(?i)unauthorized|denied|forbidden') {
            throw 'GHCR rechazó la lectura. Revisa docker login ghcr.io y el permiso read:packages.'
        }
        if ($manifest.Text -match '(?i)not found|manifest unknown') { return }
        throw "No se pudo consultar la imagen de main en GHCR. $($manifest.Text)"
    }
    if ($manifest.Text -notmatch '^sha256:[a-f0-9]{64}$') { throw 'GHCR devolvió un digest inesperado.' }
    $candidate = "$imageName@$($manifest.Text)"
    if ($candidate -eq $configuredImage -and $candidate -eq $previousImage) { return }
    if ((Test-Path -LiteralPath $rejectedPath) -and ([IO.File]::ReadAllText($rejectedPath).Trim() -eq $candidate)) { return }

    $download = Invoke-Docker @('image', 'pull', '--platform', 'linux/amd64', $candidate)
    if ($download.Code -ne 0) { throw "Falló la descarga de $candidate. $($download.Text)" }
    $inspection = Invoke-Docker @('image', 'inspect', $candidate, '--format', '{{json .Config.Labels}}')
    if ($inspection.Code -ne 0) { throw 'No se pudieron leer las etiquetas de la imagen.' }
    $labels = $inspection.Text | ConvertFrom-Json
    if ($labels.'org.opencontainers.image.source' -cne 'https://github.com/jaimefreyre/tablerito-python' -or
        $labels.'org.opencontainers.image.revision' -cne $commit) {
        throw 'La imagen no declara el repositorio y el commit esperados.'
    }
    if ((Get-MainCommit) -ne $commit) { return }

    Write-DeployLog "Actualizando Tablerito al commit $commit ($candidate)."
    try {
        Start-TableritoImage $candidate
        Save-ImageReference $candidate
    } catch {
        $failure = $_.Exception.Message
        Write-DeployLog "La versión falló. Restaurando $previousImage. $failure"
        Start-TableritoImage $previousImage
        Save-ImageReference $previousImage
        [IO.File]::WriteAllText($rejectedPath, $candidate)
        throw 'Se restauró y verificó la imagen anterior.'
    }
    Write-DeployLog "Activo y verificado en localhost:8080: $candidate"
} catch {
    Write-DeployLog "ERROR: $($_.Exception.Message)"
    exit 1
} finally {
    Pop-Location
}
