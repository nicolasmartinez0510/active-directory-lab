# Pruebas

Hay tres niveles. Solo los dos primeros pueden ejecutarse en este Mac. El tercero queda escrito para no confundirlo con un resultado ya obtenido.

## Terraform

- `terraform fmt -check` revisa el formato.
- `terraform validate` revisa la sintaxis después de inicializar cada raíz.
- `terraform test` en `terraform/tests` ejercita la red, el rechazo de una subred fuera de la VPC, los puertos, la ausencia de CIDR de ingreso, el perfil IAM sin la política administrada y las IP privadas de DC01 y CLIENT01.
- `terraform/environments/local/tests` comprueba el cerrojo de LocalStack con un proveedor simulado.
- `terraform/environments/aws/tests` acepta una cuenta coincidente y rechaza el cerrojo cerrado o una cuenta distinta.
- Con Docker en marcha, `make test-terraform` aplica el entorno local, `assert-deployed-lab.sh` consulta la API simulada y el plan siguiente tiene que devolver código 0.
- `CONFIRM=local-test` cubre idempotencia y drift. `CONFIRM=local-lifecycle` cubre parada, arranque, reinicio, reemplazo, destroy y reconstrucción. Esos comandos no entran en `make test`. El detalle está en [local-testing.md](local-testing.md).

Esas pruebas no abren una sesión en Windows ni demuestran que el proveedor acepte la misma configuración en una cuenta real.

## PowerShell y configuración

Pester 5.7.1 cubre el plan válido, el orden de las unidades, la separación de la cuenta administrativa, la ausencia de contraseñas en el plan, el ámbito de la directiva de contraseñas, el salto de BitLocker, la LAPS sin vínculo, el rechazo de un vínculo a la raíz, el rechazo de una longitud menor de 14, la creación idempotente, `-WhatIf`, un bosque ya existente, un dominio que no termina en `.test` y el análisis sintáctico de los scripts.

`make test-config` ejecuta la misma validación de esquema e invariantes fuera de Pester. Los cmdlets de Active Directory se sustituyen: macOS no tiene esos módulos.

## Directorio simulado

`make test-ad-functional` ejecuta Pester contra `ADLab.Mock` en directorios temporales. No abre LocalStack, no llama a AWS y no modifica `config/`. Cubre la validación, el plan determinista, el apply idempotente, los diez escenarios funcionales, la persistencia en otro proceso, el plan obsoleto, la baja confirmada, el objeto no administrado, el estado corrupto y el reset del directorio simulado.

Un resultado verde demuestra el adaptador JSON. No demuestra Kerberos, unión al dominio ni aplicación de GPO. Esos límites están en [ad-mock-limitations.md](ad-mock-limitations.md) y el procedimiento en [ad-functional-testing.md](ad-functional-testing.md).

## Integración real, todavía no ejecutada

Sobre Windows Server 2022 hay que probar y registrar, por separado:

- Creación del bosque `ad.empresa.test` y el reinicio del controlador.
- Resolución DNS del dominio y de DC01.
- Autenticación Kerberos de las cuatro cuentas y el cambio de contraseña inicial.
- Unión de CLIENT01 a `Computers/Testing`.
- Creación de unidades, grupos y usuarios, y una segunda ejecución idempotente.
- Aplicación efectiva de cada GPO con `gpresult`, incluidas las excepciones de USB y de instalación.
- Réplica hacia DC02, solo después de decidir desplegarlo.
- Copia de System State y un ensayo de recuperación que no produzca un USN rollback.

Hasta que esa lista se ejecute, la documentación y los resúmenes deben decir que está pendiente. Un apply verde en LocalStack no la cubre.
