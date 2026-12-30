# Tablerito de GitHub a Docker Compose en Windows

Esta guía explica el despliegue de [Tablerito](https://github.com/jaimefreyre/tablerito-python)
y cómo repetirlo en otra instalación de Windows. En el equipo ya configurado,
puedes empezar por [probar un cambio](#5-probar-un-cambio-de-punta-a-punta).

## 1. Qué sucede al hacer push

```mermaid
flowchart LR
    A["Push a main"] --> B["GitHub Actions<br/>pytest + pruebas HTTP"]
    B -->|Pasan las pruebas| C["GHCR privado<br/>imagen sha-COMMIT"]
    D["Tarea de Windows<br/>cada dos minutos"] --> E["GitHub<br/>leer el commit de main"]
    E --> F["GHCR<br/>buscar imagen de ese commit"]
    C --> F
    F -->|Imagen disponible| G["Descargar por digest<br/>y comprobar etiquetas OCI"]
    G --> H["Docker Compose<br/>recrear Tablerito"]
    H --> I["localhost:8080<br/>tablero y /healthz"]
    I -->|Pasa| J["Guardar digest en .env"]
    I -->|Falla| K["Intentar recuperar la imagen anterior"]
```

GitHub ejecuta la **integración continua** y publica la imagen. El
**despliegue** lo hace el PC con un modelo de consulta periódica, también
llamado *pull*. Windows realiza conexiones salientes a GitHub y GHCR. Puedes
mantener el puerto de Tablerito en `127.0.0.1` y prescindir de un runner
autohospedado o un webhook en el PC. El tiempo de entrega combina la duración
del pipeline, hasta dos minutos para la siguiente consulta en condiciones
normales y el tiempo de descarga y arranque.

### Tres identificadores que conviene distinguir

| Identificador | Qué identifica | Dónde verlo |
| --- | --- | --- |
| Commit, por ejemplo `f4bf7ab8cd46…` | La versión del código en Git | `git log -1` y el encabezado de Actions |
| Etiqueta `sha-<commit>` | El nombre bajo el que se publica una imagen | Detalles del paquete GHCR y resumen de Actions |
| Digest `sha256:…` | El contenido de un manifiesto de imagen | GHCR, resumen de Actions y `.env` después de desplegar |

Una etiqueta es un nombre que puede apuntar a otro manifiesto. El digest
identifica el manifiesto que se descargó y permite volver a desplegar esa
misma versión. El actualizador usa la etiqueta para **encontrar** la imagen
y el digest para **arrancarla**.

## 2. Qué hace cada archivo

| Archivo | Función |
| --- | --- |
| [Dockerfile](../Dockerfile) | Fija las imágenes base por digest, instala dependencias desde `uv.lock` y define las etapas `test` y `runtime`. |
| [Workflow](../.github/workflows/docker.yml) | Prueba la aplicación y el contenedor. Entrega a GHCR la imagen que se probó. |
| [compose.yaml](../compose.yaml) | Define Tablerito, el puerto local, el volumen de adjuntos y las opciones de ejecución. |
| [update-tablerito.ps1](../scripts/update-tablerito.ps1) | Consulta Git y GHCR, comprueba la imagen, actualiza Compose y registra el resultado. |
| [run-tablerito-hidden.py](../scripts/run-tablerito-hidden.py) | Arranca PowerShell sin asignarle una consola y devuelve su resultado al Programador de tareas. |
| [deploy.sh](../deploy.sh) | Despliega manualmente un digest con un shell POSIX. La tarea Windows usa el script PowerShell. |
| `.env` | Configuración local de Compose. Guarda el digest activo, el puerto y el modo de ejecución. Está excluido de Git. |

El `Dockerfile` usa una etapa con `pytest` y una etapa de ejecución con
Python, Flask y Waitress. `uv sync --locked` hace fallar el build si el
archivo de dependencias y el lockfile están desalineados. La imagen final
ejecuta Tablerito como usuario `10001` y comprueba `/healthz` desde el
contenedor. Compose expone Waitress en `127.0.0.1:8080` y monta un volumen
para los archivos de adjuntos. [Guía oficial de uv en Docker](https://docs.astral.sh/uv/guides/integration/docker/).

### El workflow en GitHub

1. Un pull request ejecuta `verify` con permisos de lectura del repositorio.
   Un push a `main` o un tag que coincide con `v*` también ejecuta esas pruebas.
2. `verify` construye la etapa de pruebas, ejecuta `pytest` y construye la
   imagen de ejecución para Linux `amd64`. Añade el repositorio y el commit
   como etiquetas OCI. Levanta la imagen y comprueba el tablero, `/healthz`,
   el JavaScript y el CSS.
3. En un push exitoso, `verify` empaqueta la imagen probada como un artefacto
   temporal de Actions. El job `publish` lo descarga y recupera la imagen con
   `docker image load`. Así la imagen que se sube es la que se probó.
4. `publish` usa `GITHUB_TOKEN` con `packages: write` para enviar la imagen
   a GHCR como `sha-<commit>`. Un tag válido como `v1.0.0` añade esa etiqueta.
   La tarea de Windows sigue el commit de `main`. Publicar un tag de otro
   commit por sí solo deja a Windows siguiendo `main`.

[Documentación oficial de publicación de imágenes con GitHub Actions](https://docs.github.com/en/actions/tutorials/publish-packages/publish-docker-images).

### Preparar un repositorio propio

Para repetir el pipeline en un repositorio nuevo, crea un repositorio privado
vacío en tu cuenta de GitHub. En una copia de trabajo sin Git, incluye
`Dockerfile`, `compose.yaml`, `uv.lock` y `.github/workflows/docker.yml`
junto con la aplicación y sus pruebas. El siguiente ejemplo usa una URL
de marcador. En un repositorio que ya tiene `origin`, verifica el remoto
con `git remote -v` antes de decidir dónde subir.

```powershell
git init -b main
git add -- .
git diff --cached --name-only
# Comprueba que .env, dist/ y archivos de adjuntos estén fuera del índice.
git commit -m "Configura Tablerito con Docker y GitHub Actions"
git remote add origin https://github.com/TU_USUARIO/TU_REPOSITORIO.git
git push -u origin main
```

En **Actions**, verifica que ambos jobs terminen correctamente. El workflow
deriva el nombre de la imagen del repositorio, por lo que se publicará como
`ghcr.io/tu_usuario/tu_repositorio`. En **Packages**, verifica que el paquete
sea privado. Para usar el actualizador de este proyecto con tu nuevo paquete,
busca y reemplaza `jaimefreyre/tablerito-python` en
`scripts/update-tablerito.ps1` antes de instalarlo. Cambia esa misma
referencia en los comandos de arranque y recuperación de esta guía.

### La tarea en Windows

1. `git ls-remote` obtiene el commit remoto de `main` con Git Credential
   Manager. Esta consulta no modifica la copia local.
2. `docker buildx imagetools inspect` resuelve la etiqueta de ese commit a
   un digest. Si Actions aún no publicó la etiqueta o la CI falló, la
   versión actual sigue sirviendo.
3. Si hay un digest nuevo, el script lo descarga y comprueba las etiquetas
   OCI de repositorio y commit. Relee `main` antes de sustituir el contenedor
   para evitar desplegar un candidato que ya quedó atrás.
4. Ejecuta `docker compose up` con `--no-build --pull never --wait`. Compose
   reutiliza la imagen descargada y conserva el volumen. El script prueba
   `/healthz` y la página del tablero. Solo entonces cambia `.env`.
5. Si el arranque o las pruebas fallan, intenta levantar el digest anterior.
   Cuando recupera y verifica el servicio, registra el digest rechazado para
   evitar intentos repetidos con esa misma imagen.

Las dos autenticaciones del PC son independientes. Git Credential Manager
da acceso al repositorio privado y el inicio de sesión de Docker da acceso
al paquete privado. El `GITHUB_TOKEN` del pipeline pertenece al runner.
[Autenticación y permisos de GHCR](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry).

## 3. Arrancar en otro PC con Windows

Estos pasos usan Git for Windows con Git Credential Manager y Docker Desktop
con contenedores Linux. Trabaja en PowerShell bajo el mismo usuario que
mantendrá la sesión iniciada. La imagen publicada es Linux `amd64`.

1. Arranca Docker Desktop y verifica el motor, Compose y Buildx.

   ```powershell
   docker --context desktop-linux version
   docker --context desktop-linux compose version
   docker --context desktop-linux buildx version
   ```

2. Clona el repositorio privado en la carpeta donde quieras mantener la
   instalación. Completa el inicio de sesión de Git si se solicita.
   Si ya tienes el repositorio, entra en su carpeta.

   ```powershell
   git clone https://github.com/jaimefreyre/tablerito-python.git
   Set-Location .\tablerito-python
   git ls-remote --exit-code origin refs/heads/main
   ```

3. Para el paquete privado, inicia sesión con un
   [token clásico con `read:packages`](https://github.com/settings/tokens/new?scopes=read:packages)
   de una cuenta que tenga acceso. Pégalo en el prompt de Docker cuando pida
   la contraseña. Docker Desktop guarda la credencial de registro. Así la
   tarea de Windows puede usarla bajo ese usuario.

   ```powershell
   docker --context desktop-linux login ghcr.io --username jaimefreyre
   ```

4. En GitHub, abre **Actions**, selecciona una ejecución exitosa de
   **Tablerito CI/CD** que corresponda a `main` y copia la referencia completa
   de **Imagen publicada**. Incluye `ghcr.io/…@sha256:…`. Si todavía no
   existe una ejecución exitosa, publica primero el workflow en `main`.

5. En una instalación nueva, guarda la referencia en `.env` y arranca
   Tablerito. El siguiente bloque se detiene si detecta un `.env` existente.
   Para una instalación que ya tiene configuración, edita únicamente
   `TABLERITO_IMAGE` y verifica que `TABLERITO_PORT` sea `8080`.

   ```powershell
   $image = Read-Host 'Pega la referencia completa de Imagen publicada'
   if ($image -cnotmatch '^ghcr\.io/jaimefreyre/tablerito-python@sha256:[a-f0-9]{64}$') {
       throw 'Se esperaba la referencia de GHCR con el digest completo de Tablerito.'
   }
   if (Test-Path -LiteralPath .env) {
       throw 'Ya existe .env. Revisa la configuración local antes de continuar.'
   }

   docker --context desktop-linux image pull --platform linux/amd64 $image
   if ($LASTEXITCODE -ne 0) { throw 'Falló la descarga de GHCR.' }

   @(
       "TABLERITO_IMAGE=$image"
       'TABLERITO_PORT=8080'
       'TABLERITO_ENVIRONMENT=development'
   ) | Set-Content -LiteralPath .env -Encoding ascii

   docker --context desktop-linux compose up -d --no-build --pull never --wait
   if ($LASTEXITCODE -ne 0) { throw 'Compose no pudo arrancar Tablerito.' }
   Invoke-RestMethod 'http://localhost:8080/healthz'
   ```

   Espera `status : ok` y abre [el tablero local](http://localhost:8080).
   En modo `development` Tablerito simula notificaciones. Si conectas un
   servicio real, la configuración de producción también necesita
   `NOTIFICATIONS_URL` y `NOTIFICATIONS_API_KEY`.

   [Variables de entorno de Docker Compose](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/).

## 4. Instalar la tarea automática

Ejecuta este bloque en la raíz del repositorio, con Tablerito descargado,
`.env` configurado y Python para Windows disponible como `pythonw.exe`.
Crea una tarea para tu usuario actual que empieza al
minuto siguiente y se repite cada dos minutos. La primera ejecución manual
del bloque sirve para verificar que la tarea puede consultar GitHub y Docker.

```powershell
$ErrorActionPreference = 'Stop'
$name = 'Tablerito GHCR Auto Deploy'
if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
    throw 'La tarea ya existe. Consulta su estado antes de modificarla.'
}

$project = (Get-Location).Path
$source = Join-Path $project 'scripts\update-tablerito.ps1'
if (-not (Test-Path -LiteralPath $source)) {
    throw 'Ejecuta el bloque desde la raíz del repositorio.'
}

$state = Join-Path $env:LOCALAPPDATA 'TableritoDeploy'
New-Item -ItemType Directory -Path $state -Force | Out-Null
$installed = Join-Path $state 'update-tablerito.ps1'
$launcher = Join-Path $state 'run-tablerito-hidden.py'
Copy-Item -LiteralPath (Join-Path $project 'scripts\run-tablerito-hidden.py') -Destination $launcher
# El BOM de UTF-8 permite que Windows PowerShell 5.1 lea los acentos.
$code = [IO.File]::ReadAllText($source)
[IO.File]::WriteAllText($installed, $code, [Text.UTF8Encoding]::new($true))

$shell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$pythonw = (Get-Command pythonw.exe).Source
$docker = (Get-Command docker.exe).Source
$git = (Get-Command git.exe).Source
$arguments = '"{0}" "{1}" "{2}" "{3}" "{4}"' -f $launcher, $project, $shell, $docker, $git
$action = New-ScheduledTaskAction -Execute $pythonw -Argument $arguments -WorkingDirectory $project
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 2)
$trigger.Repetition.StopAtDurationEnd = $false
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Actualiza Tablerito desde GHCR para main.'
Start-ScheduledTask -TaskName $name
```

La tarea se ejecuta con la sesión de Windows iniciada. Si el equipo está
apagado o Docker Desktop está detenido, la actualización queda pendiente
hasta que pueda ejecutarse una consulta. La tarea usa copias locales de
los scripts y el `compose.yaml` del directorio indicado. Cuando cambies esos
archivos, revisa los cambios y actualiza la copia o el Compose por separado.
Los cambios en el **código de la app** llegan dentro de la imagen y sí se
despliegan solos. Si llevas la solución a otro repositorio, adapta en el
script la URL del remoto, el nombre del paquete y el valor de la etiqueta
OCI de origen. Si cambias el puerto, adapta Compose y las verificaciones HTTP.

[Programar tareas con PowerShell](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/register-scheduledtask).

## 5. Probar un cambio de punta a punta

Para un primer ejercicio, cambia el texto del enlace de marca en
[board.html](../tablerito/templates/board.html) de `Tablerito` a
`Tablerito · prueba de despliegue`. Conserva `{{ board.name }}`, que
muestra `Curso Cloud-Native` en la prueba de humo. Haz el cambio en una rama,
abre un pull request y fusiónalo cuando pase la CI. En un repositorio de
práctica que admite push directo, puedes ensayarlo así:

```powershell
git switch main
git pull --ff-only origin main
# Cambia el texto del enlace de marca en tablerito/templates/board.html.
git diff -- tablerito/templates/board.html
git add -- tablerito/templates/board.html
git commit -m "Actualiza el texto de marca del tablero"
git push origin main
```

Sigue el mismo commit en las tres capas:

| Capa | Evidencia esperada |
| --- | --- |
| GitHub Actions | El workflow corresponde al commit y los jobs de pruebas y publicación terminan en verde. |
| GHCR | El resumen de Actions muestra `sha-<commit>` y un digest. |
| PC | El log dice `Activo y verificado`, el contenedor usa ese digest y el tablero muestra el cambio. |

También puedes obtener el digest de GHCR desde PowerShell y compararlo
con el que muestra `docker inspect` más abajo:

```powershell
$latest = git ls-remote --exit-code origin refs/heads/main
if ($LASTEXITCODE -ne 0) { throw 'Falló la lectura de main.' }
$commit = ($latest -split '\s+')[0]
docker --context desktop-linux buildx imagetools inspect "ghcr.io/jaimefreyre/tablerito-python:sha-$commit" --format '{{.Manifest.Digest}}'
```

Desde la raíz del proyecto, estos comandos son de lectura:

```powershell
$name = 'Tablerito GHCR Auto Deploy'
Get-ScheduledTask -TaskName $name | Select-Object TaskName, State
Get-ScheduledTaskInfo -TaskName $name |
    Select-Object LastRunTime, LastTaskResult, NextRunTime

$log = Join-Path $env:LOCALAPPDATA 'TableritoDeploy\update.log'
if (Test-Path -LiteralPath $log) {
    Get-Content -LiteralPath $log -Tail 12 -Encoding UTF8
}

docker --context desktop-linux compose ps
$id = docker --context desktop-linux compose ps -q tablerito
docker --context desktop-linux inspect --format '{{.Config.Image}} {{.State.Health.Status}}' $id
Invoke-RestMethod 'http://localhost:8080/healthz'
(Invoke-WebRequest 'http://localhost:8080/' -UseBasicParsing).StatusCode
```

Con la tarea en reposo, `LastTaskResult = 0` indica que terminó sin error.
Una consulta sin cambios puede devolver `0` sin escribir una línea nueva.
Para confirmar un despliegue, compara el digest del contenedor con el
resumen de Actions. En la prueba inicial de esta instalación, el
[pipeline del commit `f4bf7ab`](https://github.com/jaimefreyre/tablerito-python/actions/runs/49853351726)
publicó el digest `sha256:f9f8746ac0c840a28e77dadb4ac52e18535b35310849114aedad876016dea080`.
La ejecución programada lo desplegó y el tablero respondió HTTP 200.

## 6. Diagnóstico y recuperación

| Síntoma | Qué comprobar y cómo resolverlo |
| --- | --- |
| Falla `verify` | Abre los logs del job. Si falló `pytest`, reproduce con `docker build --target test -t tablerito:test .` y `docker run --rm --network none tablerito:test`. Corrige el error y sube el arreglo. |
| Falla `publish` | Revisa el permiso `packages: write` y el acceso del repositorio al paquete en GitHub. Verifica que el workflow pertenezca al repositorio esperado. |
| GitHub Actions está en verde, pero Windows sigue en el digest anterior | Comprueba que la ejecución corresponda al commit actual de `main`, que la tarea esté habilitada y que Docker Desktop funcione. Revisa `NextRunTime` y el log. |
| GHCR responde `unauthorized` | Repite `docker login ghcr.io --username jaimefreyre` con un token de lectura válido y acceso al paquete. Usa el mismo usuario de Windows que ejecuta la tarea. |
| El script no puede consultar `main` | Ejecuta `git ls-remote --exit-code origin refs/heads/main` en una terminal de la misma sesión. Renueva el inicio de sesión de Git si se solicita. |
| Compose falla al publicar el puerto | Comprueba quién usa el puerto con `Get-NetTCPConnection -LocalPort 8080 -State Listen`. Identifica el proceso antes de realizar cambios. |
| Falla la imagen nueva | Abre el log de la tarea y `docker compose logs --tail 80 tablerito`. Si la reversión se completó, verifica el digest anterior y `/healthz`. El próximo commit exitoso da un nuevo candidato. |

Para **volver manualmente a un digest conocido**, pausa primero la tarea
para que no vuelva a instalar el commit actual de `main`. Espera a que
termine una ejecución en curso. Luego descarga el digest anterior,
actualiza `TABLERITO_IMAGE` en `.env` y levanta el servicio:

```powershell
Disable-ScheduledTask -TaskName 'Tablerito GHCR Auto Deploy'
# Espera a que la tarea deje de estar en Running antes de seguir.
$previous = Read-Host 'Pega la referencia de GHCR con el digest de la imagen anterior'
if ($previous -cnotmatch '^ghcr\.io/jaimefreyre/tablerito-python@sha256:[a-f0-9]{64}$') {
    throw 'Se esperaba la referencia completa de la imagen anterior.'
}
docker --context desktop-linux image pull --platform linux/amd64 $previous
if ($LASTEXITCODE -ne 0) { throw 'Falló la descarga de la imagen anterior.' }
notepad .env
# Guarda TABLERITO_IMAGE= con la referencia completa que acabas de descargar.
docker --context desktop-linux compose up -d --no-build --pull never --wait
if ($LASTEXITCODE -ne 0) { throw 'Falló la recuperación con Compose.' }
Invoke-RestMethod 'http://localhost:8080/healthz'
```

Mientras la tarea esté deshabilitada, puedes validar el arreglo en GitHub.
Cuando quieras volver a seguir `main`, ejecuta
`Enable-ScheduledTask -TaskName 'Tablerito GHCR Auto Deploy'`. Un digest
que ya fue rechazado y revertido sigue registrado en
`%LOCALAPPDATA%\TableritoDeploy\rejected-image.txt`. La forma habitual de
reanudar el despliegue de un cambio fallido es subir un commit corregido.

Al reemplazar el contenedor hay una pausa breve. Las tarjetas y el vínculo
entre cada tarjeta y sus adjuntos viven en memoria y se reinician. El
volumen conserva los archivos, y recuperar una imagen anterior no recupera
la memoria del proceso. Usa `docker compose down` para detener el servicio
conservando el volumen. La opción `--volumes` elimina ese volumen y se usa
en CI con datos descartables. [Recreación de servicios con Docker Compose](https://docs.docker.com/reference/cli/docker/compose/up/).
