# CLI de administración

La CLI es `powershell/cli/Invoke-ADLab.ps1`, invocada por los destinos `make ad-*`. Usa PowerShell 7. El perfil elige a la vez el estado deseado, el directorio simulado, los planes, los backups y la auditoría. Las consultas leen ese directorio. Las altas y los cambios escriben solo su estado deseado. El directorio simulado cambia en `ad-apply`.

## Perfiles

| Perfil | Directorio | Inicialización |
| --- | --- | --- |
| `base` | `var/adlab` | `make ad-init PROFILE=base` |
| `demo` | `var/adlab-demo` | `make ad-demo` |

La precedencia es el perfil escrito en el comando, después la variable `ADLAB_PROFILE`, y por último `base`. `make ad-demo` siempre prepara el perfil demo, aunque `ADLAB_PROFILE` indique otro. Un nombre distinto de `base` o `demo` se rechaza y no crea directorios.

`ad-status` muestra el perfil activo y las rutas de trabajo, del estado deseado y de `state.json`. Si falta `state.json`, el comando termina con código 3 y el mensaje `ADLAB_STATE_MISSING` incluye la inicialización de ese perfil. No crea el directorio.

Un plan guardado en un perfil no se aplica sobre el otro. El directorio de destino queda igual. `ad-reset` también afecta solo al perfil elegido.

```bash
make ad-init PROFILE=base
make ad-status PROFILE=base
make ad-demo
make ad-status PROFILE=demo
make ad-users PROFILE=demo
make ad-groups PROFILE=demo
make ad-ou PROFILE=demo
make ad-computers PROFILE=demo
make ad-policies PROFILE=demo
make ad-plan PROFILE=demo
make ad-apply PROFILE=demo
make ad-audit PROFILE=demo
ADLAB_PROFILE=demo make ad-status
```

`-StoreRoot` sigue disponible para apuntar a un directorio aislado en las pruebas. No se combina con `-Profile`.

## Destinos

| Comando | Efecto |
| --- | --- |
| `make ad-init` | Copia `config/` al perfil base, o inicializa el demo si `PROFILE=demo` |
| `make ad-validate` | Valida el estado deseado del perfil seleccionado |
| `make ad-plan` | Calcula y guarda el plan de ese perfil sin aplicarlo |
| `make ad-apply` | Aplica el último plan de ese perfil |
| `make ad-status` | Muestra el perfil, sus rutas y los cambios pendientes |
| `make ad-users` | Lista usuarios simulados del perfil |
| `make ad-groups` | Lista grupos simulados del perfil |
| `make ad-ou` | Muestra el árbol de OU del perfil |
| `make ad-computers` | Lista equipos simulados del perfil |
| `make ad-policies` | Lista definiciones del perfil |
| `make ad-audit` | Muestra la auditoría del perfil |
| `make ad-demo` | Crea `var/adlab-demo` si todavía no existe |
| `make ad-reset` | Vacía el estado simulado del perfil. Exige `CONFIRM=ad-reset` |
| `make test-ad-functional` | Ejecuta Pester del adaptador simulado |

`make ad-init` no hace nada si el `state.json` de ese perfil ya existe. `make ad-init PROFILE=demo` prepara el mismo directorio que `make ad-demo`. Ninguno abre Docker ni AWS.

## Confirmaciones

| Operación | Valor |
| --- | --- |
| Reset del directorio simulado | `CONFIRM=ad-reset` |
| Apply con borrados | `CONFIRM=ad-apply-destructive` |
| Recuperar un backup | `CONFIRM=ad-recover` en el comando `recover` |
| Registrar una baja en el estado deseado | `CONFIRM=delete` en el comando `retire` |
| Inyectar drift de prueba | `-ConfirmTestDrift` en el comando `drift` |

El drift de prueba solo acepta `description`, `enabled`, `organizationalUnit` y `department`. No es un destino de Make.

## Ejemplos

La salida tabular es la predeterminada. `-Output json` entrega JSON.

```bash
pwsh -NoProfile -File powershell/cli/Invoke-ADLab.ps1 -Noun users -Verb show -Identity adm.jmorales
pwsh -NoProfile -File powershell/cli/Invoke-ADLab.ps1 -Noun users -Verb create \
  -SamAccountName dev.lsoto -GivenName Lina -Surname Soto -DisplayName 'Lina Soto' \
  -Description 'Fictitious development employee added after the baseline.' \
  -OrganizationalUnit Users/Development -Department Development \
  -Groups Standard-Users,Development-Users
pwsh -NoProfile -File powershell/cli/Invoke-ADLab.ps1 -Noun users -Verb move \
  -Identity dev.lsoto -OrganizationalUnit Users/IT
pwsh -NoProfile -File powershell/cli/Invoke-ADLab.ps1 -Noun users -Verb disable \
  -Identity dev.lsoto
pwsh -NoProfile -File powershell/cli/Invoke-ADLab.ps1 -Noun groups -Verb add-member \
  -GroupName IT-Support -Member dev.lsoto
pwsh -NoProfile -File powershell/cli/Invoke-ADLab.ps1 -Noun computers -Verb create \
  -Name WS-DEV-01 -Class workstation -OrganizationalUnit Computers/Workstations \
  -Description 'Fictitious development workstation. It is not domain joined.'
pwsh -NoProfile -File powershell/cli/Invoke-ADLab.ps1 -Noun policies -Verb show \
  -OrganizationalUnit Computers/Testing
```

`users disable` deshabilita la cuenta, le quita los grupos y la mueve a `DisabledUsers` en el estado deseado. El objeto sigue existiendo hasta un `retire` explícito y un apply confirmado.

## Códigos de salida

| Código | Situación |
| --- | --- |
| 0 | Operación aceptada |
| 1 | Uso incorrecto, perfil desconocido, plan de otro perfil o estado deseado inválido |
| 2 | El plan ya no coincide con el estado deseado o con el directorio |
| 3 | Falta `state.json` o no supera la comprobación de integridad |
| 4 | Falta una confirmación |

## Auditoría

`make ad-audit` lee `audit.jsonl`. Cada línea trae fecha UTC, identificador de operación, tipo, identificador del objeto, acción, valores anterior y posterior, resultado, error y el plan aplicado. Es el registro de esta aplicación. No es el registro de eventos de Windows y no contiene contraseñas.
