# Límites de LocalStack Community 4.14.0

Estas diferencias se comprobaron contra la imagen `localstack/localstack:4.14.0` en `linux/arm64`, sin token de cuenta. No se cambiaron Terraform 1.11.3 ni el proveedor AWS 6.74.0. Un plan vacío en este simulador no demuestra Active Directory, DNS del dominio, Kerberos ni GPO.

## Opciones DHCP y etiquetas

`CreateDhcpOptions` acepta `TagSpecifications` y las descarta. `DescribeDhcpOptions` y `DescribeTags` devuelven `Tags: []`. El proveedor envía las etiquetas solo en la creación, así que el estado queda con las etiquetas por defecto en `tags` y `tags_all` vacío. El plan siguiente propone siempre el mismo cambio in-place.

`CreateTags` sí persiste el mapa. Un apply de actualización también lo hace, y el plan posterior queda vacío. El entorno local ejecuta `scripts/local/ensure-dhcp-tags.sh` al crear o reemplazar las opciones DHCP. El módulo compartido sigue declarando las etiquetas para AWS. No se ignoran `tags` ni `tags_all`.

## AMI ficticia

LocalStack no devuelve la arquitectura, el modo de arranque, ENA ni el mapeo EBS como Terraform los escribió. Sin `ignore_changes` sobre esos atributos, cada plan reemplaza `aws_ami.placeholder` y, con ella, las instancias. El recurso local ignora solo esa lectura. La AMI no contiene Windows Server.

## Direcciones privadas e interfaces

`RunInstances` con `PrivateIpAddress` falla con `IP already in use` cuando una instancia terminada sigue mostrando `10.100.1.10` o `10.100.1.20`, aunque la interfaz ya no exista. El proveedor reintenta esa llamada durante decenas de minutos.

`CreateNetworkInterface` con la misma dirección sí responde, y `RunInstances` con `NetworkInterfaceId` también, incluso si la interfaz figura todavía unida a la instancia que se está apagando. DC01 y CLIENT01 usan por eso una `aws_network_interface` propia, con `delete_on_termination = false`. En el proveedor 6.74.0 el bloque nuevo `primary_network_interface` no permite fijar ese atributo, así que se conserva `network_interface`. El plan avisa que está en desuso.

`DetachNetworkInterface` de la interfaz primaria responde `OperationNotPermitted`. `DeleteNetworkInterface` sí la borra cuando la instancia ya terminó. `make local-destroy` termina primero las instancias, borra esas dos interfaces por la API y después completa el destroy de Terraform. La reserva `10.100.1.11` no se borra en ese paso intermedio.

Después de un reemplazo, `DescribeInstances` sigue listando las instancias terminadas con la dirección antigua. La dirección vigente pertenece a la interfaz administrada. Esa lectura no genera cambios en el plan y no impide el siguiente `CreateNetworkInterface`.

La VPC trae su tabla de rutas principal, además de `adlab-local-rt-private`. LocalStack también deja la VPC por defecto `172.31.0.0/16`. Ninguna de las dos pertenece al estado del laboratorio y el destroy no debe borrarlas.

## Cifrado, IP pública y grupos en la instancia

La lectura del volumen raíz puede decir que está cifrado aunque el pedido local haya sido `encrypted = false`. Esa diferencia reemplazaría la instancia. El módulo ignora solo `root_block_device[0].encrypted`. En AWS el cifrado sigue siendo obligatorio y el valor se envía al crear.

La misma edición puede informar `associate_public_ip_address = true`. El argumento no puede convivir con una interfaz ya creada, así que no se fija en la instancia. La interfaz no recibe dirección pública. El plan ignora la lectura del atributo para no reemplazar la instancia. La comprobación de la API mira `PublicIpAddress`, no ese indicador.

Los grupos de seguridad están en la interfaz. La lista de la instancia puede volver vacía; no se usa para decidir el grupo efectivo.

## IMDSv2, créditos y servicios ausentes

IMDSv2 y los créditos de CPU quedan activos solo en el entorno AWS. LocalStack 4.14 rechaza las lecturas posteriores. No hay KMS en el perfil local, así que el cifrado EBS local permanece desactivado. No hay Internet Gateway, NAT Gateway ni endpoints de VPC.

La edición Community no conserva la simulación al borrar el contenedor. El estado de Terraform sí permanece. `CONFIRM=local-reset make local-reset` sirve cuando la API ya no tiene el laboratorio y el estado local sigue apuntando a los identificadores viejos.

## Lo que este simulador no ejecuta

No arranca Windows Server, no crea el bosque `ad.empresa.test`, no resuelve el DNS del dominio y no aplica GPO. Esos resultados siguen pendientes y están descritos en [testing.md](testing.md).
