# LocalStack en un Synology con Container Manager

Container Manager hospeda solo el contenedor de LocalStack Community 4.14.0. Terraform, el Makefile, PowerShell y el directorio simulado siguen en el equipo de desarrollo. El entorno local rechaza cualquier endpoint que no sea `http://127.0.0.1:4566` o `http://localhost:4566`, y el Compose publica el puerto únicamente en el loopback del NAS. Un túnel SSH hace que ese loopback sea el `localhost` del equipo donde corre Terraform.

Este montaje simula las APIs de EC2, IAM y STS. No arranca Windows Server, no crea el bosque `ad.empresa.test`, no resuelve DNS del dominio y no aplica GPO. El resultado de un apply sigue siendo el descrito en [local-development.md](local-development.md) y [localstack-limitations.md](localstack-limitations.md).

## Qué queda en cada equipo

| Pieza | Dónde corre |
| --- | --- |
| Contenedor `adlab-localstack` | Synology, proyecto `adlab` de Container Manager |
| Estado de Terraform `terraform/environments/local/terraform.tfstate` | Equipo de desarrollo |
| `make local-init`, `make local-plan`, `make local-apply`, `make local-destroy`, `make local-health` | Equipo de desarrollo, con el túnel abierto |
| `make ad-*` y `make test-ad-functional` | Equipo de desarrollo. No usan LocalStack |
| `make local-up`, `make local-down`, `make local-logs`, `make local-status`, `make local-reset` | Docker de la máquina donde corre `make`. No operan el contenedor del NAS |

`make local-reset` además comprueba que `adlab-localstack` haya sido creado con el `docker-compose.yml` de esa misma copia del repositorio. El contenedor creado por Container Manager no cumple esa condición.

## Condiciones del NAS

- DSM 7.2 o posterior, con el paquete **Container Manager** instalado desde el Centro de paquetes. En 7.2 ese paquete sustituye a Docker y añade la página **Proyecto**, que es la que lee `docker-compose.yml`.
- Memoria libre para el límite del Compose: 768 MB y un CPU para el contenedor, además de lo que DSM ya usa. Un NAS con 2 GB puede quedarse corto; míralo en el Monitor de recursos antes de dejar el proyecto arrancado.
- Salida HTTPS a Docker Hub para descargar `localstack/localstack:4.14.0`. No hace falta cuenta de LocalStack ni `LOCALSTACK_AUTH_TOKEN`.
- SSH activado en **Panel de control > Terminal y SNMP**, solo para el túnel. No abras el puerto 4566 en el cortafuegos: el Compose no lo publica en la LAN.
- Arquitectura compatible con la imagen. Entra por SSH y ejecuta `uname -m`:
  - `aarch64`: el `docker-compose.yml` del repositorio ya fija `platform: linux/arm64`.
  - `x86_64`: en la copia que subas al NAS cambia esa línea a `platform: linux/amd64`. La etiqueta de imagen sigue siendo `4.14.0`.
  - `armv7l`: esta imagen no tiene variante de 32 bits. Container Manager no puede ejecutarla.

La copia del NAS es la única que lleva `linux/amd64` cuando el equipo lo necesita. El archivo del repositorio permanece en `linux/arm64` porque el flujo de macOS está fijado a Apple Silicon.

## Crear el proyecto

1. En File Station, dentro de la carpeta compartida `docker` que crea Container Manager, crea `adlab`. La ruta habitual es `/volume1/docker/adlab`; si el volumen no es `volume1`, usa el que muestre File Station.
2. Copia allí el `docker-compose.yml` del repositorio. En un NAS `x86_64`, ajusta `platform` antes de subirlo.
3. Abre **Container Manager > Proyecto > Crear**.
4. Nombre del proyecto: `adlab`. Ruta: la carpeta del paso 1. Origen: subir el `docker-compose.yml` ya copiado, o pegarlo en el editor.
5. En el paso del portal web, deja **desactivado** el acceso por Web Station. Ese portal publicaría el servicio fuera del loopback.
6. Confirma con **Hecho** y arranca el proyecto. Si el asistente no lo deja en marcha, en el proyecto usa **Acción > Build** y después **Acción > Start**. Build crea el contenedor a partir de la imagen; Start lo arranca. No hay Dockerfile que construir.
7. No cambies la política de reinicio. El Compose deja `restart: "no"`: tras un reinicio del NAS el contenedor permanece parado. La edición Community tampoco conserva la simulación al parar el proceso.

Comprueba el bucle local desde SSH en el NAS:

```bash
sudo docker port adlab-localstack
curl -fsS http://127.0.0.1:4566/_localstack/health
```

`docker port` tiene que mostrar `4566/tcp -> 127.0.0.1:4566`. Si aparece `0.0.0.0:4566`, Container Manager reescribió el mapeo: edita el YAML del proyecto, conserva `"127.0.0.1:4566:4566"`, vuelve a construir y a arrancar. El JSON de salud tiene que traer la edición `community`, la versión `4.14.0` y los servicios `ec2`, `iam` y `sts` en `available` o `running`.

El contenedor se llama `adlab-localstack`, no pide privilegios y no monta el socket de Docker. No le añadas volúmenes para “guardar el laboratorio”: la persistencia de Cloud Pods es de pago y este repositorio no la configura. Al parar o limpiar el proyecto, la simulación desaparece. El estado de Terraform, que está en el equipo de desarrollo, se conserva.

## Túnel desde el equipo de desarrollo

Cierra antes cualquier LocalStack local. `make local-up` en el Mac ocuparía el mismo `127.0.0.1:4566` y el túnel no podría abrirse.

En una terminal que quede abierta:

```bash
ssh -N -L 4566:127.0.0.1:4566 USUARIO@IP_DEL_NAS
```

`USUARIO` es una cuenta del NAS con SSH permitido. `-N` no abre shell; `-L` publica el puerto solo en el loopback del equipo de desarrollo. En otra terminal, dentro del repositorio:

```bash
curl -fsS http://127.0.0.1:4566/_localstack/health
make setup
make local-init
make local-plan
make local-apply
```

`make setup` no habla con el NAS. `make local-init`, `make local-plan` y `make local-apply` usan el endpoint local y, con el túnel abierto, aplican el laboratorio sobre el contenedor del Synology. `make local-apply` aprueba el plan porque el destino ya está forzado a LocalStack. No uses estos comandos para el entorno AWS.

Después del apply:

```bash
make local-outputs
make local-health
```

`make local-health` consulta `127.0.0.1:4566`, compara la simulación con el diseño y exige un plan vacío. No necesita el Docker del Mac.

Para parar, cierra el túnel y en Container Manager usa **Acción > Stop** sobre el proyecto `adlab`. **Clean** equivale a `docker compose down`: borra el contenedor de ese proyecto y vacía la simulación. El siguiente arranque pide otro `make local-apply` con el túnel abierto. Destruir el estado desde el equipo de desarrollo sigue pidiendo `CONFIRM=local-destroy make local-destroy`, también con el túnel abierto.

## Límites de este montaje

- No publiques `4566` en `0.0.0.0` ni apuntes `localstack_endpoint` a la IP del NAS. La validación de `terraform/environments/local` lo rechaza, y el Compose del repositorio ata el puerto al loopback a propósito.
- No actives el portal de Web Station, un proxy inverso ni un certificado para este puerto.
- No ejecutes `make test` mientras el túnel ocupa el puerto 4566 si el Mac tiene Docker: la suite intenta `make local-up` y choca con el túnel.
- Las pruebas `test-local-idempotency`, `test-local-drift` y `test-local-lifecycle` levantan Compose en la máquina del `make`. Quedan en el flujo de [local-testing.md](local-testing.md), con Docker local.
- Los logs del contenedor se leen en Container Manager, en el detalle de `adlab-localstack`, o por SSH con `sudo docker logs --tail 200 adlab-localstack`.
- Una imagen más nueva de LocalStack pide token de cuenta. Este proyecto permanece en `4.14.0` y no se adelanta a una suscripción para hacerla arrancar.
