# Resolución de problemas

## El contenedor no pasa a healthy

`make doctor` confirma que Docker responde. `make local-status` muestra el contenedor `adlab-localstack` y el JSON de salud. La edición esperada es `community` y la versión `4.14.0`, con `ec2`, `iam` y `sts` en `available`. El puerto solo escucha en `127.0.0.1:4566`.

Si el puerto está ocupado, se detiene el otro proceso antes de cambiar el mapeo. No se publica el puerto en todas las interfaces. Una imagen más nueva pide `LOCALSTACK_AUTH_TOKEN`; este proyecto no lo configura y no debe adelantarse a una cuenta de pago para salir del problema.

El aviso de que `SKIP_INFRA_DOWNLOADS` está en desuso puede aparecer en un contenedor arrancado antes de quitar esa variable. No impide el uso de EC2. El siguiente `make local-down` seguido de `make local-up` crea un contenedor sin esa variable y vacía la simulación. Después hace falta `make local-apply`.

## El plan recrea la AMI

LocalStack Community 4.14 no devuelve la arquitectura, el modo de arranque ni el disco de la AMI ficticia como Terraform los escribió. Sin ignorar esa diferencia, cada plan reemplaza `aws_ami.placeholder`. Cambiar la AMI obliga a reemplazar DC01 y CLIENT01. El recurso local ignora solo esa lectura.

## El apply dice que la IP está en uso

`RunInstances` con `PrivateIpAddress` choca con una instancia terminada que todavía muestra `10.100.1.10` o `10.100.1.20`. El proveedor puede reintentar esa llamada más de media hora. La interfaz propia de cada equipo evita ese alta: la dirección se crea con `CreateNetworkInterface` y la instancia se arranca con `NetworkInterfaceId`.

Si un apply antiguo quedó a medias y no existe ninguna interfaz en esas direcciones, `make local-apply` puede crearlas de nuevo. Cuando la API sigue rechazando el alta, se recrea solo el simulador:

```bash
make local-down
make local-up
make local-apply
```

Eso borra la simulación de este Compose. El estado de Terraform se conserva y el apply vuelve a crear lo que falte. No edites el estado a mano ni borres recursos en una cuenta real.

`DetachNetworkInterface` de la interfaz primaria responde `OperationNotPermitted`. `make local-destroy` termina las instancias y después borra esas interfaces con `DeleteNetworkInterface`.

## El plan siempre cambia las etiquetas DHCP

`CreateDhcpOptions` no guarda `TagSpecifications`. El plan muestra `LabComponent` y `Name` como altas en `tags`, y todo `tags_all` como alta, aunque la configuración no haya cambiado. El apply local ejecuta `CreateTags` con el mismo mapa. El plan siguiente tiene que quedar vacío. El detalle está en [localstack-limitations.md](localstack-limitations.md).

## Terraform no encuentra la AMI o la instancia

El identificador `ami-0123456789abcdef0` no existe en LocalStack y el proveedor falla al leer la instancia. El entorno local registra `aws_ami.placeholder` y usa ese identificador. Si el contenedor se recreó y el estado todavía apunta a objetos viejos, el plan intentará recrearlos. No se importa una AMI de la cuenta real para evitarlo.

El error `collecting instance settings: couldn't find resource` también apareció cuando el recurso pedía IMDSv2 o créditos de CPU. Esos bloques quedan activos solo en AWS.

La misma edición puede responder un volumen cifrado aunque el pedido local haya sido lo contrario. Esa lectura reemplazaría la instancia, así que el módulo ignora `root_block_device[0].encrypted`. El grupo efectivo está en la interfaz primaria. `associate_public_ip_address` no se puede fijar junto con esa interfaz; el plan ignora la lectura para no reemplazar el equipo. La comprobación mira que `PublicIpAddress` siga vacía.

## La comprobación denuncia una ruta por defecto o una IP pública

`assert-deployed-lab.sh` aplana las rutas y los rangos antes de contarlos. Una tabla principal con la ruta local de la VPC no es una ruta `0.0.0.0/0`. Si el mensaje aparece, hay que revisar si alguien agregó una Internet Gateway o una ruta en la tabla `adlab-local-rt-private`. El entorno local no debe tener ninguna de las dos.

## PowerShell aborta en el editor

`pwsh` puede terminar con un error de instrucciones ARM cuando el proceso queda dentro del sandbox. Se vuelve a lanzar con permisos completos del sistema, que es lo que hace `make test-powershell`. Pester tiene que ser exactamente 5.7.1. `make setup` lo instala sin marcar PSGallery como repositorio de confianza.

## Un comando de AWS podría salir del laboratorio

Si `make aws-plan` no pide perfil, región y cuenta, no se continúa. El ejemplo versionado usa la cuenta `000000000000` y `allow_real_aws = false`, y tanto el script como Terraform deben rechazarlo. Un endpoint `amazonaws.com` dentro de `environments/local`, o `127.0.0.1:4566` dentro de `environments/aws`, también debe fallar en `assert-local-boundary.sh`.

## El directorio no responde

En esta etapa es el resultado esperado. LocalStack no implementa Kerberos, LDAP ni las GPO. Las pruebas de ese comportamiento están en [testing.md](testing.md) y solo pueden hacerse después de promover DC01 en Windows Server.
