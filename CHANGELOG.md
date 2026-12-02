# Changelog

## 0.1.2

Añade un directorio simulado administrable desde macOS. No instala Active Directory, no cambia Terraform y no despliega AWS.

- `ADLab.Common` calcula un plan de reconciliación con identificadores estables. `ADLab.Mock` lo aplica sobre JSON local, con bloqueo, integridad y auditoría de la aplicación.
- `ADLab.Windows` permanece como adaptador de cmdlets. Esta versión no lo ejecuta ni lo certifica.
- La CLI `powershell/cli/Invoke-ADLab.ps1` y los destinos `make ad-*` operan el directorio sin LocalStack.
- `config/profiles/demo` agrega la empresa ficticia sin modificar los cuatro usuarios ni los siete grupos de `config/`.
- `make test-ad-functional` cubre los diez escenarios contra el adaptador simulado.
- Los comandos `make ad-*` seleccionan `base` (`var/adlab`) o `demo` (`var/adlab-demo`) con `PROFILE` o `ADLAB_PROFILE`. El perfil del comando gana. `ad-status` muestra el perfil y sus rutas. Si falta el estado, `ADLAB_STATE_MISSING` indica la inicialización correspondiente y no crea el directorio.

## 0.1.1

Estabiliza el laboratorio local sobre LocalStack Community 4.14.0. No añade funciones de Active Directory ni cambia las protecciones del entorno AWS.

- Las opciones DHCP locales reciben sus etiquetas con `CreateTags`, porque `CreateDhcpOptions` descarta `TagSpecifications`. El módulo compartido mantiene las etiquetas declaradas.
- DC01 y CLIENT01 usan una interfaz de red propia. Reemplazar la instancia ya no pide otra vez la dirección privada y no choca con `IP already in use`.
- `make local-destroy` termina las instancias y borra esas interfaces primarias antes de completar el destroy. LocalStack rechaza desconectarlas.
- Nuevos comandos: `local-inspect`, `local-health`, `local-reset`, `test-static`, `test-local-idempotency`, `test-local-drift` y `test-local-lifecycle`.
- `make test` sigue sin incluir pruebas que reemplacen o destruyan el laboratorio. Después del apply local exige un plan vacío.

## 0.1.0

Primera base del laboratorio: red privada, grupos, IAM, AMI ficticia, DC01, CLIENT01 y la reserva de DC02, con los mismos módulos preparados para un entorno AWS todavía no desplegado.
