# Pruebas del entorno local

Las pruebas de esta página hablan solo con `http://127.0.0.1:4566` y con las credenciales ficticias `test`. No forman parte de `make test` cuando modifican o destruyen el laboratorio.

## Comandos de inspección

```bash
make local-status
make local-outputs
make local-inspect
make local-health
```

`local-status` muestra el contenedor, la edición, la versión y si existe `terraform/environments/local/terraform.tfstate`. `local-inspect` enumera la simulación. `local-health` exige LocalStack Community 4.14.0 con EC2, IAM y STS disponibles, contrasta la API con el diseño privado y ejecuta `terraform plan -detailed-exitcode`. El código 0 significa que no hay cambios. El código 2 significa que el plan propone cambios y la comprobación falla. El código 1 es un error.

## Idempotencia

```bash
CONFIRM=local-test make test-local-idempotency
```

Aplica dos veces. Después de cada apply el plan tiene que devolver 0. Un plan con código 2 no se considera éxito.

## Drift

```bash
CONFIRM=local-test make test-local-drift
```

Cambia por la API la etiqueta `Name` de la VPC a `adlab-local-vpc-drift`. El plan debe detectarlo con código 2. El apply restaura `adlab-local-vpc`. El plan siguiente debe devolver 0. Si el proceso se interrumpe, el script vuelve a escribir la etiqueta declarada.

## Ciclo de vida

```bash
CONFIRM=local-lifecycle make test-local-lifecycle
```

Detiene, arranca y reinicia DC01 y CLIENT01. Después los reemplaza con `terraform apply -replace` sobre `module.compute.aws_instance.this["dc01"]` y `module.compute.aws_instance.this["client01"]`. Tras cada operación comprueba las IP, la reserva `10.100.1.11`, los grupos en las interfaces y un plan vacío. Al final destruye y reconstruye el laboratorio. El resultado queda en el temporal `adlab-lifecycle-results.txt`.

Parar o reiniciar una instancia solo cambia el estado que LocalStack publica. No arranca Windows.

## Destroy y reset

```bash
CONFIRM=local-destroy make local-destroy
CONFIRM=local-reset make local-reset
```

`local-destroy` elimina los recursos del estado local. No toca el estado de `terraform/environments/aws`.

`local-reset` recupera el caso en el que la simulación desapareció y Terraform conserva identificadores viejos. Exige el proyecto Compose `adlab`, el backend local y el endpoint de loopback. Si la API todavía tiene el laboratorio, o si hay recursos de otro origen dentro del mismo simulador, no borra el estado ni el contenedor. Si la simulación está vacía, recrea solo el contenedor de este Compose, comprueba que sigue vacía, copia el estado a `terraform/environments/local/state-backups/` y entonces lo retira. No usa `docker system prune` ni borra imágenes. Después hay que ejecutar `make local-apply`.

## Suite habitual

```bash
make doctor
make test-terraform
make test-powershell
make test-config
make lint
make test
```

`make test` incluye la comprobación estática del arreglo DHCP, `terraform test`, Pester, la configuración JSON y, con Docker, un apply local seguido de un plan que debe quedar vacío. No incluye idempotencia, drift, ciclo de vida, destroy ni reset.

## Resultados del 1 de diciembre de 2026

Se ejecutaron sobre LocalStack Community 4.14.0 en `127.0.0.1:4566`, con Terraform 1.11.3 y el proveedor AWS 6.74.0. No se llamó a AWS real.

| Comprobación | Resultado |
| --- | --- |
| `make doctor`, `make test-static`, `make test-config`, `make test-powershell`, `make lint` | Aprobadas. Pester: 14 pruebas, 0 fallos. `terraform test`: 5 en módulos, 1 plan local y 3 guardas AWS simuladas. |
| `make test` | Aprobada. El apply local terminó y el plan siguiente devolvió código 0. |
| `CONFIRM=local-test make test-local-idempotency` | Aprobada. Dos apply y dos planes vacíos. |
| `CONFIRM=local-test make test-local-drift` | Aprobada. El plan detectó `adlab-local-vpc-drift` con código 2, el apply restauró `adlab-local-vpc` y el plan siguiente quedó vacío. |
| `CONFIRM=local-lifecycle make test-local-lifecycle` | Aprobada. Parada, arranque y reinicio de DC01 y CLIENT01, reemplazo de ambas, destroy, ausencia de la VPC del laboratorio, conservación de las VPC ajenas y reconstrucción con plan vacío. |
| `CONFIRM=local-reset` con el laboratorio presente | Rechazado, como corresponde. No borró el estado. Make devolvió 2 porque la receta sale con 1. |
| `make local-down` y después `CONFIRM=local-reset make local-reset` | Aprobado. El estado se conservó al bajar el contenedor. El reset lo copió a `terraform/environments/local/state-backups/terraform.tfstate.20261201T175449Z`, retiró la copia activa y reinicializó Terraform. El estado de AWS no existía y no se tocó. |
| Apply posterior al reset | Aprobado. 95 recursos creados, inventario conforme y plan vacío. |

El último plan, después del ciclo de vida y de `make local-health`, devolvió: `No changes. Your infrastructure matches the configuration.` El proveedor avisa que `network_interface` está en desuso. Se conserva ese bloque porque `primary_network_interface` no permite `delete_on_termination = false` en el proveedor 6.74.0.
