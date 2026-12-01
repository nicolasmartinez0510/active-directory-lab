# Implementación en servidores propios

El destino de la empresa son servidores Windows físicos. Terraform y LocalStack no se trasladan a esa sala: sirven para fijar la red lógica, los puertos y la definición del directorio antes de tocar los equipos.

```mermaid
flowchart LR
  subgraph lab ["Laboratorio actual"]
    json["config JSON"]
    scripts["Scripts PowerShell"]
    modules["Módulos Terraform"]
  end

  subgraph aws ["Etapa intermedia opcional"]
    ec2["EC2 privado Windows Server 2022"]
  end

  subgraph site ["Sitio propio"]
    dc["DC01 físico"]
    member["CLIENT01 físico"]
    future["DC02 físico, más adelante"]
  end

  json --> scripts
  modules --> ec2
  scripts --> ec2
  scripts --> dc
  dc --> member
  dc -.-> future
```

## Qué se reutiliza

- `config/*.json` y sus esquemas, después de sustituir `ad.empresa.test` por un subdominio de un dominio registrado. Los scripts actuales rechazan esa sustitución hasta que se revise la guarda: es deliberado para que un entorno de producción no herede el sufijo de laboratorio por accidente.
- El orden de instalación: bosque, DNS, unidades, grupos, usuarios, directiva de contraseñas del dominio y GPO sobre una unidad de pruebas.
- La matriz de puertos de [security.md](security.md), aplicada en el firewall de los servidores y en la red física.
- Las direcciones pueden cambiar. Hay que mantenerlas fijas en DNS y en las opciones que reciban los clientes. La reserva `.11` sigue siendo la dirección prevista del segundo controlador.

## Qué no se reutiliza

- La VPC, los grupos de seguridad de AWS, el rol de Session Manager y la AMI ficticia.
- El cifrado EBS y el acceso por SSM. En el sitio propio el acceso de consola es físico o por la red de administración, que tampoco debe publicar RDP hacia redes no confiables.
- LocalStack y el estado de Terraform local.

## Condiciones previas

Dos servidores con Windows Server 2022, hora sincronizada, discos con copia fuera del propio controlador y un nombre DNS definitivo. El primero se promueve con `Install-ADDS.ps1` solo cuando el dominio ya sea el de producción y la contraseña DSRM esté fuera del repositorio. El segundo no se promociona hasta completar las pruebas de [testing.md](testing.md), incluida una restauración de System State.

CLIENT01 físico, o una máquina de pruebas equivalente, entra en `Computers/Testing` antes de ampliar el vínculo de las GPO. Los clientes Windows 10 y Windows 11 se prueban aparte. BitLocker se deja apagado hasta cerrar la custodia de claves.
