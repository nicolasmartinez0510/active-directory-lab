# Modelo de datos del directorio simulado

El estado deseado sigue siendo JSON. El directorio actual es otro JSON, con formato propio, y no forma parte de la configuración versionada. Ninguno de los dos es un directorio LDAP.

## Identidad

Cada objeto recibe un identificador estable en minúsculas. El distinguished name se calcula a partir de la OU y se escapan los caracteres reservados de un RDN. Renombrar la ruta mueve el objeto; no lo borra ni lo vuelve a crear.

| Objeto | Identificador | Ejemplo |
| --- | --- | --- |
| Usuario | `user:` + sAMAccountName | `user:adm.jmorales` |
| Grupo | `group:` + nombre | `group:standard-users` |
| OU | `ou:` + ruta | `ou:users/it` |
| Equipo | `computer:` + nombre | `computer:ws-dev-01` |
| Política | `policy:` + nombre | `policy:gpo-sec-firewall` |

`sAMAccountName` y el UPN se comparan sin distinguir mayúsculas. El UPN debe ser el sAMAccountName más `@ad.empresa.test`. No se aceptan `administrator`, `guest` ni `krbtgt`. Los equipos simulados no pueden llamarse DC01, DC02 ni CLIENT01: esos nombres pertenecen a la infraestructura.

## Estado deseado

`config/` sigue siendo la línea base: dominio `ad.empresa.test`, trece OU, siete grupos y cuatro usuarios. `Test-ADLabConfiguration` rechaza una OU o un conteo de cuentas distinto. El plano funcional acepta ampliaciones controladas cuando el archivo vive en el directorio de trabajo, no en `config/`.

| Archivo | Contenido |
| --- | --- |
| `domain.json` | FQDN, NetBIOS y la reserva de DC02 |
| `organizational-units.json` | Nombre, padre y descripción |
| `groups.json` | Ámbito, categoría, modelo de acceso y miembros de grupo |
| `users.json` | Cuenta, OU, grupos y departamento |
| `policies.json` | Directiva de contraseñas del dominio y definiciones de GPO |
| `computers.json` | Equipos simulados. Si falta, el alta lo crea vacío |
| `retirements.json` | Borrados explícitos. No se infieren por ausencia |

Los ámbitos de grupo son `Global`, `DomainLocal` y `Universal`. Las categorías son `Security` y `Distribution`. El modelo de acceso separa el papel (`role`, grupo global) del recurso (`resource`, grupo de dominio local). Una cuenta no entra directamente en un grupo de recurso: el anidamiento previsto es cuenta, grupo global, grupo de dominio local. Eso describe membresía, no permisos sobre un archivo real.

Una cuenta deshabilitada no conserva grupos. La cuenta administrativa solo pertenece a `IT-Administrators` y vive en `Users/Administration`. Una cuenta de servicio vive en `ServiceAccounts` y no entra en `IT-Administrators` ni en `Standard-Users`. Nadie se agrega a Domain Admins, Enterprise Admins, Schema Admins, Administrators ni Domain Users.

## Estado actual

Cada perfil conserva sus propios archivos. `var/adlab/state.json` y `var/adlab-demo/state.json` tienen `formatVersion` 1. Guardan el dominio, los objetos y un campo `integrity` con la huella del contenido. La escritura usa un archivo temporal y un `state.lock` exclusivo. Un JSON ilegible o una huella distinta producen `ADLAB_STATE_CORRUPT`. Antes de una baja confirmada y después de un apply se copia el archivo a `backups/` dentro del mismo perfil. `var/` está fuera de Git.

No hay contraseñas. El atributo `credentialStatus` vale `not-simulated`. Los equipos tienen `domainJoined` en falso y `simulated` en verdadero.

## Políticas

La directiva de contraseñas permanece en el dominio: longitud mínima 14, complejidad activa, historial 24 y cifrado reversible desactivado. Las GPO conservan los estados ya definidos.

| Estado | Significado en el directorio simulado |
| --- | --- |
| `registry-defined` | Valores revisados y presentes en la lista permitida |
| `shell-pending-validation` | Definición vacía, todavía no comprobada en Windows |
| `disabled-pending-design` | BitLocker, deshabilitado hasta diseñar el depósito de claves |

Un vínculo nuevo solo puede apuntar a `Computers/Testing`. La consulta por OU o por equipo recorre los ancestros, ordena por distancia y por `order`, y devuelve `evaluated: false`. No calcula precedencia LSDO, bloqueo de herencia, vínculos forzados, filtrado de seguridad, filtrado WMI ni loopback.

## Perfil de demostración

`config/profiles/demo` añade Development, Finance, cuentas ficticias, un grupo de recurso `DL-Dev-FileShare`, la cuenta de servicio `svc.backup` y cuatro equipos. `make ad-demo` lo fusiona en `var/adlab-demo/desired` y aplica el plan allí. Los JSON de `config/` no cambian. Una segunda ejecución encuentra `.demo-profile` y no vuelve a fusionar.

## Plan

El plan compara la huella del estado deseado con la del estado actual. Ordena las operaciones por dependencia: dominio, OU de menor a mayor profundidad, grupos, usuarios, equipos, políticas, membresías, vínculos y, al final, borrados. Guardar el plan no modifica `state.json`.

Un objeto que desaparece del JSON deseado queda como no declarado. Solo se propone borrarlo si `retirements.json` lo nombra y el apply recibe `CONFIRM=ad-apply-destructive`. Las doce GPO de la línea base no se pueden retirar.
