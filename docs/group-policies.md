# Directivas de grupo

Cada responsabilidad tiene su propia GPO. Las que restringen el puesto se vinculan a `Computers/Testing`, nunca a la raíz del dominio. El orden de vínculo declarado es único. Las excepciones `GPO-SEC-USBAllow` y `GPO-SEC-SoftwareInstallationAllow` tienen un orden más prioritario y se aplican solo a `USB-Allowed` o a `Software-Installation-Allowed`; Usuarios autenticados conserva lectura sin aplicación.

La directiva de contraseñas no es una de estas GPO. Se configura en el ámbito del dominio, como se describe en [active-directory.md](active-directory.md).

## Estado de cada directiva

| GPO | Estado en el repositorio | Qué hace el script |
| --- | --- | --- |
| `GPO-SEC-LocalAdministrators` | Cascarón pendiente | Crea la GPO vacía. No escribe grupos restringidos hasta validarlos en Windows. |
| `GPO-SEC-WindowsDefender` | Valores de registro documentados | Deja `DisableAntiSpyware`, `DisableRealtimeMonitoring` y `DisableBehaviorMonitoring` en 0. |
| `GPO-SEC-Firewall` | Valores de registro documentados | Enciende el firewall de los perfiles Domain, Private y Public y bloquea el ingreso por defecto. |
| `GPO-SEC-ScreenLock` | Valor de registro documentado | `InactivityTimeoutSecs = 900`. |
| `GPO-SEC-USBRestrictions` | Valor de registro documentado | `Deny_All = 1` para almacenamiento extraíble. |
| `GPO-SEC-USBAllow` | Excepción | `Deny_All = 0`, solo para el grupo autorizado. |
| `GPO-SEC-SoftwareInstallation` | Valor de registro documentado | `DisableMSI = 1`. No se usa el valor 2. |
| `GPO-SEC-SoftwareInstallationAllow` | Excepción | `DisableMSI = 0` para el grupo autorizado. |
| `GPO-SEC-WindowsLAPS` | Registro definido, sin vínculo | Crea la GPO y no la vincula. El esquema solo se actualiza con una confirmación aparte. |
| `GPO-SEC-Audit` | Cascarón pendiente | No inventa subcategorías de auditoría avanzada. |
| `GPO-SYS-WindowsUpdate` | Valores de registro documentados | `NoAutoUpdate = 0` y `AUOptions = 3`. |
| `GPO-SEC-BitLocker` | Desactivada | El script la omite. No se habilita sin un mecanismo de recuperación. |

Los valores anteriores están limitados por una lista exacta de clave y nombre. Cualquier otra combinación hace fallar la validación. Siguen pendientes de una pasada real con GPMC: la herencia efectiva, el orden frente a otras GPO, los ADMX que Windows muestra en la consola y el resultado de `gpresult` en CLIENT01.

Windows LAPS necesita el esquema correspondiente y clientes que lo soporten. La GPO usa `BackupDirectory = 2`, longitud 20 y edad 30 bajo `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS`. Esa escritura no sustituye la actualización de esquema ni demuestra que la contraseña de administrador local se esté almacenando.

Las políticas específicas de Windows 10 y Windows 11 no se cubren con CLIENT01. Hay que repetirlas en clientes reales.

## Exportación, restauración y retirada

`powershell/policies/Export-GPO.ps1` acepta `Export`, `Restore` y `Unlink`. El nombre tiene que existir en el plan. La copia se rechaza si la ruta cae dentro del repositorio. `Unlink` también rechaza un vínculo cuyo destino sea la raíz del dominio.

El procedimiento previsto, todavía no ejecutado, es:

1. Exportar la GPO a un directorio fuera del repositorio antes de cambiarla.
2. Aplicar el cambio sobre `Computers/Testing`.
3. Comprobar el resultado con `gpresult` en CLIENT01.
4. Si el efecto no es el esperado, restaurar la copia o quitar el vínculo. Quitar el vínculo no borra la GPO.

BitLocker sigue fuera de este circuito hasta decidir dónde se custodian las claves de recuperación y quién puede leerlas.
