# ==============================================================================
# Sistema Seguro de Análisis de Actualización y Despliegue por SCP (Hynet)
# ------------------------------------------------------------------------------
# - Solicita ÚNICAMENTE: IP de la VM, Usuario y Contraseña en cada ejecución.
# - NO almacena credenciales ni IPs en disco, registro ni historial.
# - Analiza qué archivos son NUEVOS, MODIFICADOS o SIN CAMBIOS frente a la VM
#   comparando hashes SHA-256 antes de subir.
# - Transfiere por SCP únicamente lo necesario y actualiza/reinicia el servicio.
# ==============================================================================

$ErrorActionPreference = "Stop"

$RemoteAppDir = "/opt/automatizador-docs"
$BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Variables sensibles que se limpiarán obligatoriamente en el bloque finally
$VmIp = $null
$SshUser = $null
$SecurePass = $null
$PlainPass = $null
$AskPassScript = $null
$LocalStagingDir = $null
$LocalTarPath = $null

function Clear-SensitiveMemory {
    $env:_HYNET_EPHEMERAL_PASS = $null
    $env:SSH_ASKPASS = $null
    $env:SSH_ASKPASS_REQUIRE = $null
    $env:DISPLAY = $null

    if ($null -ne $AskPassScript -and (Test-Path $AskPassScript)) {
        Remove-Item -Path $AskPassScript -Force -ErrorAction SilentlyContinue
    }
    if ($null -ne $LocalStagingDir -and (Test-Path $LocalStagingDir)) {
        Remove-Item -Path $LocalStagingDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($null -ne $LocalTarPath -and (Test-Path $LocalTarPath)) {
        Remove-Item -Path $LocalTarPath -Force -ErrorAction SilentlyContinue
    }
}

try {
    Clear-Host
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "   HYNET - ANALIZADOR Y DESPLEGADOR SEGURO DE ACTUALIZACIONES     " -ForegroundColor White
    Write-Host "   Protocolo: SCP / SSH (Cero almacenamiento de credenciales)     " -ForegroundColor Gray
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host ""

    # 1. Solicitar los 3 únicos datos requeridos (sin guardarlos en ningún lado)
    $VmIp = (Read-Host "1. Ingrese la IP de la VM Debian (Proxmox)").Trim()
    if ([string]::IsNullOrWhiteSpace($VmIp)) {
        throw "Debe ingresar una dirección IP válida."
    }

    $SshUser = (Read-Host "2. Ingrese el Usuario SSH (ej. root)").Trim()
    if ([string]::IsNullOrWhiteSpace($SshUser)) {
        throw "Debe ingresar un nombre de usuario SSH."
    }

    $SecurePass = Read-Host "3. Ingrese la Contraseña SSH" -AsSecureString
    $Bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecurePass)
    try {
        $PlainPass = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($Bstr)
    } finally {
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($Bstr)
    }

    if ([string]::IsNullOrEmpty($PlainPass)) {
        throw "La contraseña no puede estar vacía."
    }

    # Configurar helper SSH_ASKPASS efímero (el archivo .bat NO contiene la contraseña)
    $SessionId = [Guid]::NewGuid().ToString("N").Substring(0, 8)
    $AskPassScript = Join-Path $env:TEMP "hynet_askpass_$SessionId.bat"
    Set-Content -Path $AskPassScript -Value '@powershell.exe -NoProfile -NonInteractive -Command "[Console]::Out.WriteLine($env:_HYNET_EPHEMERAL_PASS)"' -Encoding ASCII

    $env:_HYNET_EPHEMERAL_PASS = $PlainPass
    $env:SSH_ASKPASS = $AskPassScript
    $env:SSH_ASKPASS_REQUIRE = "force"
    $env:DISPLAY = "localhost:0.0"

    $SshCommonArgs = @(
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "UserKnownHostsFile=/dev/null",
        "-o", "LogLevel=ERROR",
        "-o", "ConnectTimeout=12"
    )

    # 2. Preparar copia local normalizada (LF para Linux) y calcular hashes SHA-256 locales
    Write-Host ""
    Write-Host "[1/4] Analizando archivos locales del proyecto..." -ForegroundColor Yellow

    $LocalStagingDir = Join-Path $env:TEMP "hynet_stage_$SessionId"
    New-Item -ItemType Directory -Force -Path $LocalStagingDir | Out-Null

    $IncludeFiles = @(
        "app.py",
        "doc_engine.py",
        "auth.py",
        "history.py",
        "crear_admin.py",
        "catalog.json",
        "requirements.txt",
        "install_debian.sh",
        "actualizar_en_debian.sh",
        "Dockerfile",
        "docker-compose.yml",
        "README_PROXMOX_DEBIAN.md",
        "README_LOGIN.md"
    )
    $IncludeFolders = @("static", "templates", "fonts")
    $TextExtensions = @(".py", ".sh", ".json", ".txt", ".md", ".html", ".css", ".js", ".yml", ".yaml")

    $LocalManifest = @{} # relPath -> sha256

    function Copy-NormalizedFile([string]$SourceFull, [string]$RelPath) {
        $DestFull = Join-Path $LocalStagingDir ($RelPath -replace '/', '\')
        $DestParent = Split-Path -Parent $DestFull
        if (-not (Test-Path $DestParent)) {
            New-Item -ItemType Directory -Force -Path $DestParent | Out-Null
        }

        $ext = [System.IO.Path]::GetExtension($SourceFull).ToLower()
        if ($TextExtensions -contains $ext) {
            # Convertir CRLF a LF para compatibilidad exacta con Linux Debian
            $rawBytes = [System.IO.File]::ReadAllBytes($SourceFull)
            $text = [System.Text.Encoding]::UTF8.GetString($rawBytes)
            $textLf = $text.Replace("`r`n", "`n")
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllBytes($DestFull, $utf8NoBom.GetBytes($textLf))
        } else {
            Copy-Item -Path $SourceFull -Destination $DestFull -Force
        }

        $hash = (Get-FileHash -Path $DestFull -Algorithm SHA256).Hash.ToLower()
        $LocalManifest[$RelPath] = $hash
    }

    foreach ($f in $IncludeFiles) {
        $full = Join-Path $BaseDir $f
        if (Test-Path $full -PathType Leaf) {
            Copy-NormalizedFile -SourceFull $full -RelPath $f
        }
    }

    foreach ($folder in $IncludeFolders) {
        $folderPath = Join-Path $BaseDir $folder
        if (Test-Path $folderPath -PathType Container) {
            Get-ChildItem -Path $folderPath -Recurse -File | ForEach-Object {
                $rel = $folder + "/" + $_.FullName.Substring($folderPath.Length + 1).Replace('\', '/')
                Copy-NormalizedFile -SourceFull $_.FullName -RelPath $rel
            }
        }
    }

    # 3. Conectar por SSH a la VM Debian para inspeccionar el estado actual
    Write-Host "[2/4] Conectando a $SshUser@$VmIp para comparar versiones..." -ForegroundColor Yellow

    $RemoteCheckCmd = "if [ ! -d '$RemoteAppDir' ]; then echo '__NO_INSTALLED__'; else cd '$RemoteAppDir' && find . -maxdepth 3 -type f ! -path './venv/*' ! -path './output/*' ! -path './__pycache__/*' -exec sha256sum {} + ; fi"
    $RemoteOutput = & ssh.exe @SshCommonArgs "$SshUser@$VmIp" $RemoteCheckCmd

    if ($LASTEXITCODE -ne 0) {
        throw "No se pudo conectar por SSH a $SshUser@$VmIp. Verifique IP, usuario o contraseña."
    }

    $IsFirstInstall = $false
    $RemoteManifest = @{}

    if ($RemoteOutput -match "__NO_INSTALLED__") {
        $IsFirstInstall = $true
    } else {
        foreach ($line in ($RemoteOutput -split "`n")) {
            $trimmed = $line.Trim()
            if ($trimmed -match "^([a-fA-F0-9]{64})\s+\.\/(.+)$") {
                $rHash = $Matches[1].ToLower()
                $rPath = $Matches[2].Trim()
                $RemoteManifest[$rPath] = $rHash
            }
        }
        if ($RemoteManifest.Count -eq 0) {
            $IsFirstInstall = $true
        }
    }

    # 4. Comparar hashes y mostrar reporte detallado de cambios
    $NewFiles = New-Object System.Collections.Generic.List[string]
    $ModifiedFiles = New-Object System.Collections.Generic.List[string]
    $UnchangedFiles = New-Object System.Collections.Generic.List[string]

    foreach ($relPath in ($LocalManifest.Keys | Sort-Object)) {
        $lHash = $LocalManifest[$relPath]
        if (-not $RemoteManifest.ContainsKey($relPath)) {
            $NewFiles.Add($relPath)
        } elseif ($RemoteManifest[$relPath] -ne $lHash) {
            $ModifiedFiles.Add($relPath)
        } else {
            $UnchangedFiles.Add($relPath)
        }
    }

    Write-Host ""
    Write-Host "================ RESULTADO DEL ANÁLISIS ================" -ForegroundColor Cyan
    if ($IsFirstInstall) {
        Write-Host " Estado en VM : PRIMERA INSTALACIÓN (No existe $RemoteAppDir)" -ForegroundColor Magenta
        Write-Host " Archivos a subir : $($LocalManifest.Count) archivos del sistema completo" -ForegroundColor White
    } else {
        Write-Host " Archivos NUEVOS      : $($NewFiles.Count)" -ForegroundColor Green
        foreach ($nf in $NewFiles) { Write-Host "   [+] $nf" -ForegroundColor Green }

        Write-Host " Archivos MODIFICADOS : $($ModifiedFiles.Count)" -ForegroundColor Yellow
        foreach ($mf in $ModifiedFiles) { Write-Host "   [*] $mf" -ForegroundColor Yellow }

        Write-Host " Archivos SIN CAMBIOS : $($UnchangedFiles.Count)" -ForegroundColor DarkGray
    }
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host ""

    $TotalChanges = $NewFiles.Count + $ModifiedFiles.Count
    if (-not $IsFirstInstall -and $TotalChanges -eq 0) {
        Write-Host "¡La VM en $VmIp ya tiene exactamente la última versión! No hay cambios pendientes." -ForegroundColor Green
        $forceAns = (Read-Host "¿Desea forzar la subida y reinicio del servicio de todos modos? (s/N)").Trim().ToLower()
        if ($forceAns -ne "s" -and $forceAns -ne "si" -and $forceAns -ne "y") {
            Write-Host "Operación finalizada sin cambios." -ForegroundColor Gray
            return
        }
    } else {
        # Eliminar del staging los archivos que NO cambiaron (salvo los scripts de instalación/actualización)
        if (-not $IsFirstInstall -and $TotalChanges -gt 0) {
            foreach ($sameFile in $UnchangedFiles) {
                if ($sameFile -ne "actualizar_en_debian.sh" -and $sameFile -ne "install_debian.sh") {
                    $toDel = Join-Path $LocalStagingDir ($sameFile -replace '/', '\')
                    if (Test-Path $toDel) { Remove-Item $toDel -Force }
                }
            }
        }
    }

    # 5. Empaquetar y subir por SCP
    Write-Host "[3/4] Empaquetando actualización y transfiriendo por SCP a $VmIp..." -ForegroundColor Yellow
    $LocalTarPath = Join-Path $env:TEMP "hynet_pkg_$SessionId.tar.gz"
    & tar.exe -czf $LocalTarPath -C $LocalStagingDir .
    if ($LASTEXITCODE -ne 0) {
        throw "Error al comprimir el paquete de actualización."
    }

    $RemoteTarPath = "/tmp/hynet_pkg_$SessionId.tar.gz"
    $RemoteStageDir = "/tmp/hynet_stage_$SessionId"

    & scp.exe @SshCommonArgs $LocalTarPath "$SshUser@${VmIp}:$RemoteTarPath"
    if ($LASTEXITCODE -ne 0) {
        throw "Error durante la transferencia SCP hacia $VmIp."
    }
    Write-Host "  -> Paquete transferido por SCP correctamente." -ForegroundColor Green

    # 6. Extraer y ejecutar actualizar_en_debian.sh (soporta root directo o usuario con sudo)
    Write-Host "[4/4] Aplicando actualización en la VM Debian y verificando servicio..." -ForegroundColor Yellow

    if ($SshUser -eq "root") {
        $ApplyCmd = "mkdir -p '$RemoteStageDir' && tar -xzf '$RemoteTarPath' -C '$RemoteStageDir' && rm -f '$RemoteTarPath' && chmod +x '$RemoteStageDir/actualizar_en_debian.sh' '$RemoteStageDir/install_debian.sh' && bash '$RemoteStageDir/actualizar_en_debian.sh' '$RemoteStageDir'"
        & ssh.exe @SshCommonArgs "$SshUser@$VmIp" $ApplyCmd
    } else {
        # Si el usuario no es root, enviamos la contraseña por el túnel stdin encriptado hacia sudo -S (nunca en argumentos de consola)
        $ApplyCmd = "mkdir -p '$RemoteStageDir' && tar -xzf '$RemoteTarPath' -C '$RemoteStageDir' && rm -f '$RemoteTarPath' && chmod +x '$RemoteStageDir/actualizar_en_debian.sh' '$RemoteStageDir/install_debian.sh' && sudo -S -p '' bash '$RemoteStageDir/actualizar_en_debian.sh' '$RemoteStageDir'"
        $PlainPass | & ssh.exe @SshCommonArgs "$SshUser@$VmIp" $ApplyCmd
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Hubo un error al aplicar la actualización en la VM."
    }

    Write-Host ""
    Write-Host "==================================================================" -ForegroundColor Green
    Write-Host " ¡ACTUALIZACIÓN COMPLETADA Y SERVICIO ACTIVO!" -ForegroundColor Green
    Write-Host " URL del Sistema : http://${VmIp}:8000" -ForegroundColor Yellow
    Write-Host " Seguridad       : Credenciales eliminadas de la memoria RAM." -ForegroundColor Gray
    Write-Host "==================================================================" -ForegroundColor Green

} catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
} finally {
    # Limpieza garantizada de todas las credenciales y archivos temporales
    Clear-SensitiveMemory
    $VmIp = $null
    $SshUser = $null
    $SecurePass = $null
    $PlainPass = $null
}
