# Tablerito

A kanban-style task board: one board with lists and cards, with attachments. It is the sample
app of the Infrastructure and Cloud-Native course, and it has problems on purpose: finding them is
the activity of session 2.

Python with Flask. The tools are in `mise.toml`, and [uv](https://docs.astral.sh/uv/) manages the
dependencies, with `pyproject.toml` and `uv.lock`: there is no need to set up a virtual environment
by hand.

## Running it

With [mise](https://mise.jdx.dev), which installs Python and uv, the commands are the same on
Windows, Mac and Linux:

```bash
mise install
mise run dev
```

`mise install` is only needed the first time; it asks whether you trust the repo's `mise.toml`.
Tablerito takes a few seconds to start. Then open http://localhost:8080.

Without mise, uv is enough: it downloads Python if you don't have a suitable one (3.12 or newer).
To install it on Mac or Linux:

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
```

On Windows (PowerShell):

```powershell
powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
```

Then, in a new terminal:

```bash
uv run python -m tablerito
```

## Tests

```bash
mise run test
```

Without mise, `uv run pytest`.

## Ejecutar con Docker

Con Docker Desktop abierto, ejecuta desde esta carpeta:

```powershell
docker compose up -d --build --wait
```

Abre [Tablerito en el puerto 8080](http://localhost:8080). El puerto solo escucha
en tu equipo. Para usar otro puerto, copia `.env.example` a `.env` y cambia
`TABLERITO_PORT`. `docker compose logs -f tablerito` muestra los logs y
`docker compose down` detiene el servicio conservando el volumen.

Si ya tienes el archivo de imagen exportado, puedes cargarlo y arrancar sin
reconstruir en un Docker de contenedores Linux amd64:

```powershell
docker image load --input dist/tablerito-linux-amd64.tar
docker compose up -d --no-build --pull never --wait
```

La imagen de ejecución usa Waitress con un usuario sin privilegios. El tablero
mantiene las tarjetas y las referencias a adjuntos en memoria, por lo que se
reinician al recrear el contenedor. El volumen conserva los archivos de adjuntos
en disco. La aplicación se ejecuta en una única instancia y está pensada para
práctica local o una red controlada.

El modo local registra notificaciones simuladas. Si tienes un servicio de
notificaciones, configura `TABLERITO_ENVIRONMENT=production`,
`NOTIFICATIONS_URL` y `NOTIFICATIONS_API_KEY` en `.env` o en el entorno del
servidor. El archivo `.env` se excluye de Git y del contexto de Docker.

## GitHub Actions

Sube el contenido de esta carpeta a la raíz de tu repositorio de GitHub, incluida
`.github/workflows/docker.yml`. El workflow utiliza la rama `main`.

- En pull requests ejecuta pytest con `uv.lock`, construye la imagen Linux amd64
  y comprueba el endpoint de salud, el tablero y sus archivos estáticos.
- En pushes a `main` publica la imagen probada como
  `ghcr.io/usuario/repositorio:sha-COMMIT` mediante el `GITHUB_TOKEN` de Actions.
- Un tag como `v1.0.0` o `v1.0.0-rc.1` publica también esa versión. El resumen
  del job de publicación incluye el digest que identifica la imagen exacta.

Consulta [la configuración de GitHub Container Registry](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)
para dar acceso a un host que necesite descargar un paquete privado.

## Desplegar una versión publicada

En un host Docker que tenga estos archivos y acceso al paquete, copia la
referencia con digest del resumen de Actions:

```bash
sh deploy.sh ghcr.io/usuario/repositorio@sha256:DIGEST
```

El script descarga esa imagen, actualiza el servicio y espera que responda
`/healthz`. Para volver a otra versión, usa su digest. El workflow entrega
la imagen al registro y este comando controla cuándo actualizar el host.

### Actualización automática en el PC con Windows

La [guía de CI/CD en Windows](docs/CI-CD-WINDOWS.md) explica el recorrido
completo, la instalación en otro PC y las comprobaciones paso a paso.

En el PC configurado, la tarea `Tablerito GHCR Auto Deploy` del Programador de
tareas consulta `main` cada dos minutos. GitHub Actions publica la etiqueta del
commit después de las pruebas. Cuando la etiqueta está disponible, el
actualizador descarga el digest, comprueba el commit de la imagen y actualiza
el servicio con Compose. Mantén la sesión de Windows iniciada, Docker Desktop
activo y las credenciales de Git y GHCR vigentes.

El actualizador comprueba la salud y el tablero en el puerto 8080. Si la
versión falla, restaura la anterior y espera otra imagen. El log está en
`%LOCALAPPDATA%\TableritoDeploy\update.log`. Las actualizaciones conservan el
volumen de adjuntos. Al recrear el contenedor se reinician las tarjetas y
las referencias a sus adjuntos porque viven en memoria.
