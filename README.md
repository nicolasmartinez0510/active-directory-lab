# Active Directory Lab

Laboratorio reproducible para diseñar un dominio de Active Directory antes de instalarlo en servidores propios. Esta etapa crea la red y las instancias como recursos simulados en LocalStack, reutiliza los mismos módulos de Terraform para un futuro entorno AWS y deja listos los scripts de Windows Server. No crea recursos en AWS ni ejecuta Active Directory.

## Objetivos

- Representar la red, los grupos de seguridad, el rol de Session Manager y las instancias DC01 y CLIENT01 como código.
- Mantener el entorno local y el entorno AWS aislados.
- Describir unidades organizativas, grupos, usuarios y políticas en JSON, sin contraseñas.
- Probar en macOS la validación de Terraform, la configuración y la lógica de PowerShell.
- Dejar documentado lo que solo puede comprobarse sobre Windows Server real.

## Arquitectura

En el equipo de desarrollo, Docker ejecuta LocalStack. Terraform habla únicamente con `http://127.0.0.1:4566` y usa credenciales ficticias. El directorio funcional se prueba con `ADLab.Mock`, un adaptador JSON que no es Active Directory. Los cmdlets reales siguen reservados para Windows Server y esta versión no los ejecuta.

```mermaid
flowchart LR
  subgraph dev ["macOS ARM64"]
    make[Makefile]
    tf[Terraform]
    pwsh[PowerShell y Pester]
    make --> tf
    make --> pwsh
  end

  subgraph localstack ["LocalStack Community 4.14.0"]
    ec2[EC2 y VPC]
    iam[IAM]
    sts[STS]
  end

  tf -->|"endpoint local"| ec2
  tf --> iam
  tf --> sts
```

La topología prevista para AWS, todavía sin desplegar, usa una VPC privada `10.100.0.0/16`, la subred `10.100.1.0/24`, DC01 en `10.100.1.10` y CLIENT01 en `10.100.1.20`. La dirección `10.100.1.11` queda reservada para un futuro DC02.

```mermaid
flowchart TB
  subgraph vpc ["VPC 10.100.0.0/16"]
    subgraph subnet ["Subred privada 10.100.1.0/24"]
      dc01["DC01 10.100.1.10"]
      reserved["Reserva DC02 10.100.1.11"]
      client["CLIENT01 10.100.1.20"]
    end
  end
  dc01 --- client
  dc01 --- reserved
```

No hay puerta de enlace a Internet, NAT Gateway ni endpoints de VPC. Las instancias no reciben IP pública y el grupo de seguridad no admite entradas desde `0.0.0.0/0`.

## Stack

| Componente | Versión fijada |
| --- | --- |
| Terraform | 1.11.3 o superior, dentro de la línea 1.x |
| Proveedor AWS | 6.74.0 |
| LocalStack | `localstack/localstack:4.14.0`, `linux/arm64` |
| Docker Compose | V2, comprobado con 5.1.1 |
| AWS CLI | 2.x |
| PowerShell | 7.7.0 en macOS; los scripts también evitan sintaxis exclusiva de esa versión para poder ejecutarse en Windows PowerShell 5.1 |
| Pester | 5.7.1 |
| Dominio de laboratorio | `ad.empresa.test` / `EMPRESA` |

Las imágenes no usan la etiqueta `latest`. La versión 4.14.0 es la última imagen Community que arranca sin token de cuenta. Las versiones calendarias de 2026 exigen una cuenta de LocalStack y no se usan en este repositorio.

## Requisitos

- macOS en Apple Silicon.
- Docker Desktop, con memoria suficiente para un contenedor de 768 MB. Este equipo tiene 8 GB de RAM y el daemon observado dispone de unos 2 GB.
- Terraform, AWS CLI, PowerShell, Python 3, jq, Git y GNU Make.
- No hace falta una cuenta de AWS para el entorno local.

Instalación orientativa:

```bash
brew install terraform awscli powershell python jq
brew install --cask docker
```

Docker Desktop se abre desde la aplicación. Pester se instala con `make setup` y queda en el perfil del usuario, sin cambiar la política de confianza de PSGallery.

## Quick start

```bash
make doctor
make setup
make local-up
make local-init
make local-plan
make local-apply
make test
```

`make setup` solo copia `.env.example` y el ejemplo de variables locales. No levanta infraestructura. `make local-apply` aprueba el plan automáticamente porque el destino ya quedó forzado a LocalStack en el puerto local. Destruir ese estado pide `CONFIRM=local-destroy`. Si la simulación desaparece y el estado local queda viejo, `CONFIRM=local-reset make local-reset` lo respalda y lo retira solo después de comprobar que la API está vacía.

El directorio simulado no necesita LocalStack. El perfil base y el perfil demo tienen estados separados:

```bash
make ad-init PROFILE=base
make ad-status PROFILE=base
make ad-demo
make ad-status PROFILE=demo
```

Sin `PROFILE` ni `ADLAB_PROFILE`, los comandos usan el perfil base. El valor escrito en el comando tiene prioridad sobre la variable. `make ad-demo` prepara `var/adlab-demo` y no modifica el perfil base, `config/` ni Terraform. `CONFIRM=ad-reset make ad-reset PROFILE=demo` vacía solo ese perfil. Una baja definitiva pide además `CONFIRM=ad-apply-destructive`. `make test-ad-functional` ejecuta los escenarios del directorio simulado.

## Comandos

`make help` es el comando por defecto. Los destinos `local-*` solo usan LocalStack. Los destinos `aws-*` exigen `AWS_PROFILE`, `AWS_REGION` y `EXPECTED_ACCOUNT_ID`, comparan la cuenta con STS y no usan `-auto-approve`. `aws-apply`, `aws-destroy`, `aws-start` y `aws-stop` además piden un valor concreto de `CONFIRM`.

El detalle está en [docs/local-development.md](docs/local-development.md), [docs/local-testing.md](docs/local-testing.md) y [docs/aws-deployment.md](docs/aws-deployment.md). Para dejar solo el contenedor de LocalStack en un NAS, el procedimiento está en [docs/synology-container-manager.md](docs/synology-container-manager.md). Los límites medidos del simulador están en [docs/localstack-limitations.md](docs/localstack-limitations.md). La administración del directorio simulado está en [docs/ad-management-cli.md](docs/ad-management-cli.md) y sus límites en [docs/ad-mock-limitations.md](docs/ad-mock-limitations.md).

## Limitaciones de LocalStack

LocalStack Community 4.14.0 responde las APIs de EC2, IAM y STS habilitadas en Compose. No arranca Windows Server, no instala Active Directory, no resuelve DNS del dominio y no aplica GPO. Una instancia puede aparecer como `running` en la API sin que exista un sistema operativo.

El cifrado EBS queda desactivado en local porque el servicio KMS no forma parte de este perfil. En el entorno AWS el cifrado es obligatorio. LocalStack tampoco implementa de forma fiable las consultas posteriores de IMDSv2 y de créditos de CPU, así que esas dos protecciones se aplican solo en el entorno AWS. La AMI local es un objeto ficticio registrado por Terraform; no contiene Windows Server. En AWS la AMI se resuelve con el catálogo oficial.

La persistencia de Cloud Pods pertenece a planes de pago y no está configurada: al bajar el contenedor, la simulación se pierde y Terraform conserva su estado local. Hay que volver a aplicar para recrearla.

La imagen 4.14.0 no recibe correcciones posteriores. Se acepta ese riesgo para no crear una cuenta ni activar un plan. Migrar a una versión mantenida es una decisión manual y queda fuera de `make setup`.

## Estructura

`terraform/modules` contiene red, seguridad, IAM y cómputo, sin datos de LocalStack. `terraform/environments/local` fija el endpoint y las credenciales ficticias. `terraform/environments/aws` resuelve la AMI oficial de Windows Server 2022 y rechaza una cuenta distinta de la configurada. `config` declara el directorio. `powershell` separa la planificación portable del adaptador de Windows. `docs` contiene la operación, la seguridad y las pruebas que siguen pendientes.

## Pruebas

`make test` ejecuta `terraform test`, Pester 5.7.1, la validación de configuración y, si Docker está disponible, un apply local seguido de un plan que debe quedar vacío. La idempotencia, el drift, el ciclo de vida y el reset piden una confirmación propia y no entran en ese comando.

`make test-ad-functional` comprueba el adaptador JSON: plan, apply, drift administrado y los escenarios de usuarios, grupos, OU, equipos y políticas declarativas. Esas pruebas no demuestran creación de dominio, autenticación Kerberos, unión al dominio, replicación ni aplicación real de GPO. Ese alcance está descrito en [docs/testing.md](docs/testing.md) y no debe marcarse como superado hasta ejecutarlo sobre Windows Server.

## Seguridad

No hay secretos en el repositorio. La contraseña DSRM y la contraseña inicial de los usuarios se reciben como `SecureString` o por variables de proceso, nunca por JSON, Terraform o user data. RDP no se publica. Session Manager queda modelado en IAM, pero una instancia privada no puede usarlo sin un camino de red que este proyecto no crea por defecto. La explicación está en [docs/security.md](docs/security.md).

## Resolución de problemas

Si LocalStack no pasa el healthcheck, o si un plan repite cambios de etiquetas DHCP o de direcciones, revisa [docs/troubleshooting.md](docs/troubleshooting.md). El primer control es `make doctor` y `make local-status`.

## Roadmap

1. Validar los scripts sobre Windows Server 2022 y registrar los resultados reales. El adaptador `ADLab.Windows` sigue sin certificarse.
2. Reutilizar el plan de `ADLab.Common` desde ese adaptador solo después de esas pruebas.
3. Completar la recuperación de BitLocker, la auditoría avanzada, los grupos restringidos y el esquema de Windows LAPS.
4. Elegir y presupuestar endpoints de VPC o una salida controlada antes de habilitar Session Manager.
5. Añadir DC02 solo después de probar la replicación y las copias de System State.
6. Trasladar la misma configuración de directorio a servidores propios, sustituyendo Terraform AWS por el procedimiento de [docs/on-premise-deployment.md](docs/on-premise-deployment.md).
