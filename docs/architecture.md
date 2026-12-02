# Arquitectura

El laboratorio separa la infraestructura simulada del directorio. LocalStack simula las APIs de red, IAM y EC2. Terraform describe esa infraestructura y la reutiliza, con otras protecciones, para un futuro despliegue en AWS. El plano funcional de Active Directory tiene dos adaptadores: `ADLab.Mock` persiste un directorio JSON en macOS y `ADLab.Windows` conserva los cmdlets para un Windows Server que esta versión no ejecuta.

## Entorno local

```mermaid
flowchart LR
  subgraph dev ["macOS ARM64"]
    make[Makefile]
    tf[Terraform 1.x]
    pwsh[PowerShell y Pester]
    make --> tf
    make --> pwsh
  end

  subgraph localstack ["LocalStack Community 4.14.0 en 127.0.0.1:4566"]
    ec2[EC2, VPC, subred, grupos]
    iam[IAM]
    sts[STS]
  end

  tf -->|"credenciales ficticias"| ec2
  tf --> iam
  tf --> sts
```

El proveedor del entorno local fija `access_key` y `secret_key` en `test`, anula la cadena de credenciales real y obliga a que cada endpoint sea `http://127.0.0.1:4566`. Un valor distinto no pasa la validación de la variable. El contenedor publica el puerto solo en la interfaz local, sin privilegios y sin montar el socket de Docker.

## Topología prevista

```mermaid
flowchart TB
  subgraph vpc ["VPC 10.100.0.0/16, DNS habilitado"]
    subgraph subnet ["Subred privada 10.100.1.0/24"]
      dc01["DC01 10.100.1.10<br/>AD DS y DNS"]
      reserved["ENI reservada 10.100.1.11<br/>DC02 no desplegado"]
      client["CLIENT01 10.100.1.20<br/>miembro en Computers/Testing"]
    end
    rt["Tabla de rutas privada, solo ruta local"]
  end
  subnet --- rt
```

No se crean Internet Gateway, NAT Gateway, direcciones elásticas ni endpoints de VPC. `map_public_ip_on_launch` y `associate_public_ip_address` quedan en falso. Las opciones DHCP anuncian `ad.empresa.test` y el servidor DNS `10.100.1.10`.

DC01 y CLIENT01 usan `t3.medium`, un volumen raíz gp3 de 60 GiB y un perfil de instancia para Session Manager. En local el volumen no se cifra y la AMI es un marcador de posición. En AWS el volumen se cifra y la AMI es `Windows_Server-2022-English-Full-Base` publicada por Amazon.

## Flujo de despliegue

```mermaid
flowchart TD
  doctor["make doctor"] --> up["make local-up"]
  up --> init["make local-init"]
  init --> plan["make local-plan"]
  plan --> apply["make local-apply"]
  apply --> check["assert-deployed-lab.sh"]
  check --> later["Windows Server, fuera de esta etapa"]
  later --> aws["Entorno AWS, solo con autorización explícita"]
```

`make local-apply` aprueba el plan porque el script de frontera ya rechazó endpoints de AWS, puertas de enlace y credenciales reales. El entorno AWS no forma parte de ese flujo y no usa `-auto-approve`.

## Estructura del dominio

```mermaid
flowchart TB
  domain["ad.empresa.test / EMPRESA"]
  domain --> users[Users]
  domain --> computers[Computers]
  domain --> servers[Servers]
  domain --> groups[SecurityGroups]
  domain --> services[ServiceAccounts]
  domain --> disabled[DisabledUsers]
  users --> admin[Administration]
  users --> it[IT]
  users --> hr[HumanResources]
  users --> mgmt[Management]
  computers --> ws[Workstations]
  computers --> nb[Notebooks]
  computers --> test[Testing]
```

CLIENT01 se une, cuando el script se ejecute en Windows, a `Computers/Testing`. Las GPO restrictivas se vinculan a esa unidad y no a la raíz del dominio.

## Diferencias entre LocalStack y AWS

| Comportamiento | Local | AWS |
| --- | --- | --- |
| Destino del proveedor | `127.0.0.1:4566` y claves `test` | Perfil, región y cuenta explícitos |
| AMI | `aws_ami` ficticia creada por Terraform | Catálogo oficial de Windows Server 2022 |
| Cifrado EBS | Desactivado; KMS no está en el perfil | Obligatorio |
| IMDSv2 y créditos `standard` | Omitidos: la API 4.14 no responde esas consultas | Activos |
| Política administrada de SSM | No se adjunta: Community no la publica | `AmazonSSMManagedInstanceCore` |
| Sistema operativo | No existe | Windows Server 2022, pendiente de validar |
| Estado | `terraform/environments/local/terraform.tfstate` | Estado separado en `environments/aws` |

La tabla de rutas principal que crea la VPC solo contiene la ruta local de la VPC. La subred usa la tabla privada administrada por Terraform, también sin ruta `0.0.0.0/0`.

## Plano funcional

`ADLab.Common` valida el estado deseado, compara identificadores estables y calcula un plan. No importa cmdlets de Active Directory. `ADLab.Mock` aplica ese plan sobre el perfil elegido (`var/adlab` o `var/adlab-demo`) o sobre un directorio temporal de pruebas. El estado deseado, el estado simulado, el estado de Terraform y LocalStack no se sustituyen entre sí.

```mermaid
flowchart LR
  desired["JSON deseado"] --> plan["Plan de reconciliacion"]
  current["state.json simulado"] --> plan
  plan --> apply["Apply autorizado"]
  apply --> current
  apply --> audit["audit.jsonl"]
```

Los objetos usan identificadores estables (`user:adm.jmorales`, `ou:users/it`). El distinguished name es un atributo calculado: un cambio de OU mueve el mismo identificador. La consulta de políticas recorre la cadena de OU ancestros y marca `appliedOnWindows` en falso. El detalle del modelo, de la CLI y de los límites está en [ad-data-model.md](ad-data-model.md), [ad-management-cli.md](ad-management-cli.md) y [ad-mock-limitations.md](ad-mock-limitations.md).
