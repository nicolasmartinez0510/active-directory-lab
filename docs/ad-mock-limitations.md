# Límites del directorio simulado

`ADLab.Mock` guarda objetos, membresías y vínculos en JSON. No implementa Active Directory. Un plan vacío significa que el JSON simulado coincide con el estado deseado, no que un controlador de dominio haya convergido.

## No está implementado

- LDAP, Kerberos, NTLM, DNS del dominio y catálogo global.
- Unión real al dominio. `domainJoined` permanece en falso.
- Evaluación de contraseñas, bloqueo de cuenta y cambio en el próximo inicio.
- Motor de GPO: herencia bloqueada, vínculos forzados, precedencia LSDO, filtrado de seguridad, filtrado WMI y loopback.
- Permisos efectivos sobre archivos, registros o grupos locales. El modelo AGDLP solo ordena membresías.
- Registro de eventos de Windows, replicación y System State.
- Cmdlets del adaptador `ADLab.Windows`. Están escritos para Windows Server y esta versión no los ejecuta.

La consulta de políticas devuelve definiciones cuya OU está en la cadena de ancestros. `evaluated` y `appliedOnWindows` salen en falso. BitLocker sigue deshabilitado y sin valores de registro. Las claves de registro que sí aparecen en `policies.json` son las que ya estaban revisadas; el directorio simulado no inventa claves nuevas.

## Lo que sí hace

- Valida referencias, nombres, anidamiento de grupos y asignaciones administrativas.
- Planifica altas, cambios, movimientos, habilitaciones, membresías y vínculos en un orden fijo.
- Rechaza un plan si el estado deseado o el directorio cambiaron después de generarlo.
- Conserva los objetos que ya no están en el JSON deseado y los informa como no declarados.
- Exige confirmación para borrar, reiniciar el directorio simulado o recuperar un backup.
- Mantiene la identidad de un usuario cuando cambia de OU o de departamento.

## Relación con los otros estados

| Estado | Ubicación | Quién lo modifica |
| --- | --- | --- |
| Configuración base | `config/` | Cambios versionados |
| Estado deseado de trabajo | `var/adlab/desired` o `var/adlab-demo/desired` | CLI del perfil seleccionado |
| Directorio simulado | `state.json` dentro del mismo perfil | `ad-apply` y el drift de prueba |
| Demostración | `var/adlab-demo` | `make ad-demo` o `PROFILE=demo` |
| Terraform y LocalStack | `terraform/environments/local` y Docker | Destinos `local-*` |

`ad-reset` sustituye el contenido simulado por un directorio vacío y deja el estado deseado, Terraform y LocalStack como estaban. El directorio de trabajo no puede ser la raíz del repositorio ni una ruta de `terraform/`.

## Paso posterior

Cuando exista un Windows Server de prueba, el mismo estado deseado puede alimentar `ADLab.Windows`. Hasta entonces la documentación debe decir que el adaptador de Windows está pendiente de ejecución real.
