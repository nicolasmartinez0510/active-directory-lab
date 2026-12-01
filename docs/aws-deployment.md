# Despliegue en AWS

El directorio `terraform/environments/aws` está preparado y no se ha aplicado. Ningún comando de este repositorio debe crear recursos reales sin una instrucción explícita de quien opera la cuenta.

## Protecciones

- El proveedor usa un perfil de AWS. No hay claves estáticas en la configuración.
- `aws_profile`, `aws_region`, `availability_zone` y `expected_account_id` no tienen valor por defecto.
- `expected_account_id` debe tener doce dígitos y no puede ser `000000000000`.
- `allow_real_aws` vale `false` hasta que se cambie a propósito en un `terraform.tfvars` que no se versiona.
- Un `precondition` compara la cuenta con `aws_caller_identity` y exige cifrado EBS.
- El ejemplo versionado deja la cuenta en ceros y el cerrojo cerrado, de modo que copiarlo no produce un plan aplicable.
- `make aws-apply` y `make aws-destroy` piden `CONFIRM` y, además, la confirmación interactiva de Terraform. No usan `-auto-approve`.

## Antes de planificar

1. Elegir una cuenta y una región de laboratorio, distintas de cualquier cuenta de producción.
2. Confirmar el presupuesto con los enlaces de [cost-management.md](cost-management.md). Decidir si Session Manager usará endpoints de VPC o una salida controlada. Ninguna de las dos se crea sola.
3. Crear `terraform/environments/aws/terraform.tfvars` a partir del ejemplo, con la cuenta real, la región, la zona y `allow_real_aws = true` solo cuando se vaya a aplicar.
4. Exportar el contexto y comprobarlo:

```bash
export AWS_PROFILE="<perfil>"
export AWS_REGION="<region>"
export EXPECTED_ACCOUNT_ID="<doce-digitos>"
make aws-init
make aws-plan
```

`scripts/aws/assert-aws-context.sh` exige esas tres variables, rechaza la cuenta de ceros, elimina `AWS_ENDPOINT_URL` y las claves estáticas, y compara `sts get-caller-identity` con la cuenta esperada. Ese script no se ejecutó contra una cuenta real durante esta etapa.

## Recursos que crearía el plan

La misma VPC, subred, grupos, rol y dos instancias del entorno local, con estas diferencias:

- AMI oficial `Windows_Server-2022-English-Full-Base`, arquitectura x86_64, virtualización HVM, dueño Amazon. Se puede fijar `ami_id` si hace falta una imagen concreta ya revisada.
- Volumen raíz gp3 cifrado.
- IMDSv2 obligatorio y créditos de CPU `standard`.
- Política administrada `AmazonSSMManagedInstanceCore` adjunta al rol.
- DC02 sigue apagado. Para desplegarlo más adelante hay que cambiar `enable_dc02` después de validar la replicación; el entorno local no permite ese cambio.

## Arranque y parada

```bash
CONFIRM=aws-stop make aws-stop
CONFIRM=aws-start make aws-start
```

El script filtra por `Project=active-directory-lab`, `ManagedBy=terraform`, `Environment=aws`, `LabComponent=compute` y `ComputerName` en `DC01`, `CLIENT01` o `DC02`. Una instancia ajena no entra en la operación. Detenerlas no elimina el costo del almacenamiento.

## Destrucción

```bash
CONFIRM=aws-destroy make aws-destroy
```

Terraform vuelve a pedir confirmación. Conviene vaciar snapshots y comprobar la consola de facturación después, porque un snapshot retenido sigue generando cargo. El procedimiento de directorio, distinto de borrar las instancias, está en [disaster-recovery.md](disaster-recovery.md).
