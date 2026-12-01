# Reglas para agentes

Este archivo fija cómo se modifica `active-directory-lab`. La documentación de operación está en `docs/` y el resumen de uso en `README.md`.

## Arquitectura

El laboratorio tiene dos raíces de Terraform aisladas:

- `terraform/environments/local` solo puede apuntar a `http://127.0.0.1:4566` o `http://localhost:4566`.
- `terraform/environments/aws` usa un perfil, una región y una cuenta explícitos. No conoce el endpoint de LocalStack.

Los módulos de `terraform/modules` no contienen endpoints, credenciales ni copias de la lógica de cada entorno. DC01 y CLIENT01 salen del módulo de cómputo. DC02 permanece apagado; su dirección `10.100.1.11` se reserva con una interfaz de red sin instancia.

LocalStack no es un sustituto de Active Directory. No se añaden contenedores, bases LDAP ni servicios que simulen Kerberos, DNS del dominio o GPO.

## Directorios

| Ruta | Responsabilidad |
| --- | --- |
| `terraform/modules` | Red, grupos de seguridad, IAM y EC2 reutilizables. |
| `terraform/environments` | Composición y protecciones de cada entorno. |
| `terraform/tests` | Pruebas de módulos con proveedor simulado. |
| `config` | Definición declarativa y esquemas JSON. |
| `powershell/modules/ADLab.Common` | Validación y plan, ejecutables en macOS. |
| `powershell/modules/ADLab.Windows` | Adaptadores de los cmdlets reales de Windows. |
| `powershell/bootstrap`, `active-directory`, `policies` | Entradas operativas para Windows Server. |
| `scripts/local` | Guardas y comandos que solo hablan con LocalStack. |
| `scripts/aws` | Confirmación de cuenta y operaciones acotadas por etiquetas. |
| `docs` | Procedimientos y límites, en español. |

## Código

- Nombres de archivos, variables, funciones y comentarios técnicos en inglés.
- Documentación para personas en español.
- Terraform con versiones explícitas, variables validadas y etiquetas `Project=active-directory-lab` y `ManagedBy=terraform`.
- PowerShell con `Set-StrictMode -Version 3.0`, `CmdletBinding`, parámetros validados y funciones de una sola responsabilidad.
- Los cmdlets de Active Directory se invocan detrás de un adaptador para poder probarlos sin el módulo de Windows.
- No se inventan claves de registro, cmdlets ni APIs. Si un valor no está confirmado en documentación de Microsoft, queda pendiente y no se escribe.

## Seguridad

- No desplegar recursos reales de AWS sin una instrucción explícita de la persona que opera el repositorio.
- No ejecutar `terraform apply` en `environments/aws` desde un flujo automático.
- No guardar contraseñas, tokens, claves privadas ni estados con secretos.
- No abrir RDP, no asignar IP pública y no autorizar `0.0.0.0/0` ni `::/0`.
- No crear NAT Gateway ni endpoints de VPC: tienen costo y requieren una decisión documentada.
- No enlazar una GPO restrictiva a la raíz del dominio.
- No habilitar BitLocker ni actualizar el esquema de LAPS como parte del flujo normal.
- El dominio de los scripts debe terminar en `.test`.

## Pruebas

Las pruebas locales cubren formato, `terraform test`, Pester y el aprovisionamiento de las APIs simuladas. Un resultado verde de esa suite no autoriza a decir que Active Directory, DNS, Kerberos o las GPO funcionan. Esa diferencia debe mantenerse en la documentación y en los resúmenes.

`make doctor` comprueba herramientas. `make setup` no despliega infraestructura.

## Ejecución

- Los comandos locales exportan credenciales `test` y anulan `AWS_PROFILE`.
- Los comandos AWS comparan `EXPECTED_ACCOUNT_ID` con `sts get-caller-identity` y rechazan `000000000000`.
- `aws-start` y `aws-stop` solo aceptan instancias con las etiquetas del laboratorio y nombres DC01, CLIENT01 o DC02.
- Las destrucciones exigen `CONFIRM` con el valor documentado. AWS además pide la confirmación interactiva de Terraform.

## Mantenimiento

Cada cambio de comportamiento actualiza el documento afectado. Se prefiere una solución pequeña y directa. Si una API de LocalStack no está disponible en la edición Community 4.14.0, se documenta el límite en lugar de activar una licencia o sustituirla por otra herramienta sin una razón concreta.
