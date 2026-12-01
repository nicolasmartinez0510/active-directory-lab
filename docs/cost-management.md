# Costos

Esta etapa no creó recursos en AWS y no fija importes. Los precios cambian por región, sistema operativo, almacenamiento y transferencia. Hay que consultarlos en la cuenta y la región elegidas antes de aplicar el entorno AWS.

Referencias oficiales:

- Instancias y licenciamiento de Windows incluido en la AMI: [precios bajo demanda de EC2](https://aws.amazon.com/ec2/pricing/on-demand/).
- Volúmenes, IOPS, rendimiento y snapshots: [precios de EBS](https://aws.amazon.com/ebs/pricing/).
- NAT Gateway, endpoints de VPC y procesamiento de datos: [precios de VPC](https://aws.amazon.com/vpc/pricing/).
- Transferencia de datos: la misma página de EC2, sección de transferencia.
- Créditos de las familias T: [créditos de CPU](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/burstable-credits-baseline-concepts.html).
- Presupuestos y alertas: [AWS Budgets](https://aws.amazon.com/aws-cost-management/aws-budgets/).

## Qué generaría cargo

Dos instancias `t3.medium` con Windows Server 2022 se facturan mientras están en ejecución. El modo `standard` evita el cargo adicional del modo ilimitado cuando se agotan los créditos; también puede limitar la CPU. Un volumen gp3 de 60 GiB por instancia se factura aunque la instancia esté detenida. Los snapshots que se creen para una AMI o para una copia siguen facturándose hasta borrarlos.

Un NAT Gateway factura por hora y por gigabyte aunque el laboratorio esté idle. Cada endpoint de interfaz de VPC factura por hora y por datos en cada zona donde se cree. Hacen falta, como mínimo, endpoints para `ssm`, `ssmmessages` y `ec2messages` si se quiere Session Manager sin NAT. No se crean en este proyecto. La alternativa de salida controlada también tiene cargo y abre más destinos de los que el laboratorio necesita. Cualquiera de las dos decisiones debe quedar escrita, con el precio vigente, antes de añadirla a Terraform.

Detener una instancia con `make aws-stop` elimina el cargo de cómputo de esas instancias etiquetadas y no elimina el cargo de EBS, snapshots, direcciones elásticas huérfanas ni de una NAT o unos endpoints que alguien hubiera agregado. La documentación de AWS sobre detener y iniciar instancias está en [Stop and start Amazon EC2 instances](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html).

## Control

Antes del primer apply real conviene un presupuesto mensual de la cuenta de laboratorio, con avisos por umbral, y una alarma cuando aparezcan NAT Gateway o endpoints no previstos. El horario de uso se cubre deteniendo DC01 y CLIENT01 al terminar la jornada. No se programa esa parada automáticamente.

## Destrucción del laboratorio

`CONFIRM=aws-destroy make aws-destroy` pide una segunda confirmación a Terraform y solo opera sobre el estado de `environments/aws`. Después hay que revisar en la consola que no queden volúmenes, snapshots, interfaces de red ni grupos elásticos. La reserva de la IP `10.100.1.11` es una interfaz del mismo estado y se destruye con él. Esta destrucción no restaura ni borra un directorio ya instalado dentro de Windows: si el controlador llegó a promoverse, primero se sigue el procedimiento de [disaster-recovery.md](disaster-recovery.md).
