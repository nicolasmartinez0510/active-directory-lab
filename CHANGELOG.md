# Changelog

## 0.1.1

Estabiliza el laboratorio local sobre LocalStack Community 4.14.0. No añade funciones de Active Directory ni cambia las protecciones del entorno AWS.

- Las opciones DHCP locales reciben sus etiquetas con `CreateTags`, porque `CreateDhcpOptions` descarta `TagSpecifications`. El módulo compartido mantiene las etiquetas declaradas.
- DC01 y CLIENT01 usan una interfaz de red propia. Reemplazar la instancia ya no pide otra vez la dirección privada y no choca con `IP already in use`.
- `make local-destroy` termina las instancias y borra esas interfaces primarias antes de completar el destroy. LocalStack rechaza desconectarlas.
- Nuevos comandos: `local-inspect`, `local-health`, `local-reset`, `test-static`, `test-local-idempotency`, `test-local-drift` y `test-local-lifecycle`.
- `make test` sigue sin incluir pruebas que reemplacen o destruyan el laboratorio. Después del apply local exige un plan vacío.

## 0.1.0

Primera base del laboratorio: red privada, grupos, IAM, AMI ficticia, DC01, CLIENT01 y la reserva de DC02, con los mismos módulos preparados para un entorno AWS todavía no desplegado.
