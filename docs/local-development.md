# Desarrollo local

Este flujo no llama a AWS. Si `AWS_PROFILE` está definido en el shell, los scripts locales lo anulan y exportan las claves ficticias `test`.

## Preparación

```bash
make doctor
make setup
```

`make doctor` comprueba Terraform 1.11 o superior, Docker, Compose, AWS CLI, PowerShell, Pester 5.7.1, Python 3, jq, Git y curl. Informa la arquitectura y la memoria. No falla porque exista un perfil de AWS, pero lo menciona.

`make setup` copia `.env.example` a `.env` y `terraform.tfvars.example` a `terraform.tfvars` solo si todavía no existen. Instala Pester 5.7.1 en el ámbito del usuario sin cambiar la política de confianza de PSGallery. No levanta contenedores ni ejecuta `terraform apply`.

## Ciclo de LocalStack

```bash
make local-up
make local-status
make local-init
make local-plan
make local-apply
make local-outputs
```

`local-up` espera el healthcheck de `http://127.0.0.1:4566/_localstack/health`. El perfil habilita solo `ec2`, `iam` y `sts`. El contenedor se llama `adlab-localstack`, usa la imagen `localstack/localstack:4.14.0` para `linux/arm64`, limita la memoria a 768 MB y un CPU, y no reinicia solo.

`local-down` detiene el contenedor y no borra el estado de Terraform. Como la persistencia de pago no está activada, la simulación desaparece. El siguiente `local-apply` la recrea a partir del estado.

`local-destroy` exige `CONFIRM=local-destroy`. Termina DC01 y CLIENT01, borra sus interfaces primarias y después destruye el resto del estado local. No abre el estado de AWS.

`local-inspect` y `local-health` contrastan la simulación con el diseño. `CONFIRM=local-reset make local-reset` solo descarta el estado local cuando la API ya no tiene el laboratorio. El procedimiento está en [local-testing.md](local-testing.md).

## Qué queda creado

Un apply correcto registra una AMI ficticia y crea:

- VPC `10.100.0.0/16` y subred `10.100.1.0/24`.
- Tabla de rutas privada, sin salida a Internet.
- Opciones DHCP con `ad.empresa.test` y DNS `10.100.1.10`.
- Grupos de seguridad del controlador y del miembro.
- Rol e instance profile `adlab-local-ssm`.
- Interfaz de red sin instancia en `10.100.1.11`.
- Instancias con etiquetas `ComputerName=DC01` (`10.100.1.10`) y `ComputerName=CLIENT01` (`10.100.1.20`).

Esas instancias no arrancan Windows. La comprobación `scripts/local/assert-deployed-lab.sh` mira la API simulada: CIDR, ausencia de IP pública, ausencia de ruta por defecto y ausencia de ingreso desde `0.0.0.0/0`.

## Credenciales del directorio

No se cargan en esta etapa. Cuando los scripts se ejecuten en Windows Server, la contraseña DSRM se pasa con `-SafeModeAdministratorPassword` o con la variable de proceso `ADLAB_DSRM_PASSWORD`. La contraseña inicial de los usuarios usa `-Password` o `ADLAB_INITIAL_USER_PASSWORD`. Ambas se convierten a `SecureString` y no se escriben en JSON, Terraform, user data ni en el registro del script. Cada usuario queda obligado a cambiarla en el primer inicio.

## PowerShell en macOS

```bash
make test-config
make test-powershell
make lint
```

`pwsh` en este equipo debe ejecutarse fuera del sandbox del editor: dentro de él el proceso aborta por instrucciones de CPU. `make` ya lo invoca en el sistema. Los módulos `ActiveDirectory` y `GroupPolicy` no están disponibles en macOS; las pruebas sustituyen esos cmdlets.

## LocalStack en un Synology

Container Manager puede hospedar el mismo contenedor, con Terraform todavía en el equipo de desarrollo y un túnel SSH hacia `127.0.0.1:4566`. Ese montaje no usa `make local-up`. El procedimiento está en [synology-container-manager.md](synology-container-manager.md).
