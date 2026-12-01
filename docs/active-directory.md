# Active Directory

El dominio `ad.empresa.test` (`EMPRESA`) es exclusivo de laboratorio. El sufijo `.test` está reservado por RFC 2606 y los scripts rechazan cualquier otro. En producción hay que usar un subdominio de un dominio registrado por la empresa y volver a validar los scripts: no basta con cambiar el JSON.

## Identidades

| Equipo | Dirección | Rol en esta etapa |
| --- | --- | --- |
| DC01 | 10.100.1.10 | Controlador y DNS. No está instalado: solo existe la definición y, en LocalStack, la instancia simulada. |
| DC02 | 10.100.1.11 | Reservado. `deployed` es `false` y no hay instancia. |
| CLIENT01 | 10.100.1.20 | Futuro miembro en `Computers/Testing`. Sirve para probar políticas de Windows Server, no las de Windows 10 u 11. |

Las cuentas son ficticias. `adm.jmorales` es la cuenta administrativa, vive en `Users/Administration`, pertenece solo a `IT-Administrators` y no se agrega a Domain Admins. `it.afernandez`, `hr.lbenitez` y `mgmt.csolis` son cuentas de uso diario en sus unidades y nunca entran en `IT-Administrators`. El grupo `Administration-Users` existe sin miembros. Las contraseñas no están en los archivos.

## Flujo de autenticación previsto

Este diagrama describe el diseño. No se ha ejecutado: no hay Kerberos ni DNS de dominio en el laboratorio local.

```mermaid
sequenceDiagram
  participant Cliente as CLIENT01
  participant DC as DC01
  Cliente->>DC: DNS de ad.empresa.test hacia 10.100.1.10
  Cliente->>DC: Kerberos AS, puerto 88
  DC-->>Cliente: TGT
  Cliente->>DC: TGS para el servicio destino
  DC-->>Cliente: Ticket de servicio
  Cliente->>Cliente: Acceso local o SMB 445 según el servicio
```

## Orden de ejecución en Windows Server

Los scripts viven en `powershell/bootstrap`, `powershell/active-directory` y `powershell/policies`. Importan `ADLab.Common` para validar el plan y `ADLab.Windows` para llamar a los cmdlets reales. Son idempotentes donde el cmdlet lo permite y aceptan `-WhatIf` en las creaciones.

1. `Install-ADDS.ps1` instala AD DS, DNS, GPMC y RSAT, y crea el bosque con `Install-ADDSForest`. Sin `-AllowRestart` termina con el código 3010 cuando Windows necesita reiniciar.
2. `Configure-DNS.ps1` aplica reenviadores solo si se pasan direcciones o si `domain.json` los declara. La lista actual está vacía y el script no llama a `Set-DnsServerForwarder`.
3. `Initialize-Domain.ps1` crea las unidades, los grupos, los usuarios y la directiva de contraseñas del dominio.
4. En CLIENT01, `Join-Domain.ps1` exige credencial e interfaz, apunta el DNS al controlador, resuelve el nombre y une el equipo. El reinicio sigue la misma regla de 3010.
5. `Configure-GPO.ps1` crea y vincula las políticas descritas en [group-policies.md](group-policies.md).

La contraseña DSRM sale de un `SecureString` o de `ADLAB_DSRM_PASSWORD`. La contraseña inicial de usuario sale de un `SecureString` o de `ADLAB_INITIAL_USER_PASSWORD`. Deben generarse en el momento, guardarse en un gestor de secretos y no escribirse en el repositorio ni en el user data de la instancia. El script exige longitud 14 y tres de las cuatro categorías habituales. `ChangePasswordAtLogon` queda en verdadero.

## Directiva de contraseñas

Se aplica con `Set-ADDefaultDomainPasswordPolicy` sobre el dominio, no como una GPO de una unidad organizativa. El valor declarado es longitud 14, complejidad activa, historial 24, edad máxima 365 días, edad mínima 1 día, bloqueo a los 5 intentos durante 15 minutos y cifrado reversible desactivado.

## Comprobaciones que siguen pendientes

Sobre Windows Server hay que verificar, y no antes, la creación del bosque, la resolución DNS, el ticket Kerberos, la unión de CLIENT01, los objetos de directorio, la aplicación de GPO, la replicación cuando exista DC02 y la copia de System State. `Test-ADLabDomainHealth` solo devuelve un resultado real cuando corre en ese sistema y puede consultar NTDS, DNS, KDC, W32Time y Netlogon.
