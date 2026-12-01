# Seguridad

## Red

Las instancias no reciben dirección pública y los grupos de seguridad no tienen reglas cuyo origen sea un CIDR. El ingreso y la salida se expresan entre el grupo del controlador y el grupo del miembro, o dentro del grupo del controlador para la replicación futura. El puerto RDP 3389 no está abierto. NetBIOS 137-139 tampoco: la resolución prevista es DNS.

Puertos permitidos hacia y entre controladores:

| Servicio | Protocolo | Puertos |
| --- | --- | --- |
| DNS | TCP y UDP | 53 |
| Kerberos | TCP y UDP | 88 |
| NTP | UDP | 123 |
| RPC endpoint mapper | TCP | 135 |
| LDAP | TCP y UDP | 389 |
| SMB | TCP | 445 |
| Cambio de contraseña Kerberos | TCP y UDP | 464 |
| LDAPS | TCP | 636 |
| Replicación DFSR | TCP | 5722 |
| Catálogo global | TCP | 3268 y 3269 |
| Active Directory Web Services | TCP | 9389 |
| RPC dinámico | TCP | 49152-65535 |

Desde el controlador hacia un miembro solo se permiten RPC 135, SMB 445 y el rango dinámico. Una salida HTTPS 443 existe únicamente si se configura una lista de destinos, y esa lista rechaza `0.0.0.0/0` y `::/0`. El valor por defecto es vacío. El grupo de seguridad de una VPC nueva puede conservar su salida por defecto; la comprobación local revisa que ninguna entrada use `0.0.0.0/0`.

## Acceso administrativo

No hay par de claves ni contraseña en el estado de Terraform. El camino previsto en AWS es Session Manager y, para RDP, el reenvío de puerto de una sesión SSM hacia 3389. El rol incluye una política propia para las acciones de sesión. En AWS también se adjunta `AmazonSSMManagedInstanceCore`. En LocalStack esa política administrada no se adjunta porque la edición Community no la publica, y el servicio SSM ni siquiera está habilitado.

Una instancia en una subred privada no puede registrarse en Systems Manager por el hecho de tener un rol. Necesita una ruta hasta los servicios `ssm`, `ssmmessages` y `ec2messages`. Las dos opciones habituales son endpoints de VPC de interfaz o una salida controlada mediante NAT. Las dos tienen costo y este proyecto no las crea. La decisión y el presupuesto están en [cost-management.md](cost-management.md). Hasta que existan, no hay administración remota de las instancias.

En AWS el volumen se cifra, IMDSv2 es obligatorio y los créditos de la instancia `t3.medium` quedan en modo `standard` para evitar un cargo ilimitado por créditos. LocalStack 4.14 no responde de forma fiable las lecturas de esos dos bloques, así que el entorno local los omite. Esa omisión no se traslada a AWS.

## Secretos

El repositorio no contiene contraseñas, tokens de LocalStack ni claves de cuenta. `.gitignore` excluye `.env`, `terraform.tfvars`, estados, claves privadas y registros. `scripts/local/assert-local-boundary.sh` busca patrones de claves de acceso, material de clave privada y propiedades `password` dentro de `config`. También rechaza un endpoint real dentro del entorno local y un endpoint de LocalStack dentro del entorno AWS.

La contraseña DSRM y la contraseña inicial se suministran en la sesión de Windows por parámetro seguro o por variable de proceso, se validan en memoria y no se escriben en el log. El log redacta asignaciones que parezcan una contraseña. Las copias de GPO y los registros deben quedar fuera del árbol del repositorio.

## Cuentas y políticas

Ningún usuario del JSON entra en Domain Admins, Enterprise Admins, Schema Admins ni Administrators. La cuenta administrativa y la cuenta diaria de IT son distintas. Las GPO restrictivas se prueban en `Computers/Testing`. BitLocker permanece desactivado hasta definir la custodia de las claves de recuperación. La extensión de esquema de LAPS no se ejecuta salvo que alguien pase `-AcknowledgeSchemaUpdate` de forma explícita.
