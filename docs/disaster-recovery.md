# Recuperación

Ninguna copia de Active Directory se ha ejecutado en este laboratorio. LocalStack no contiene el directorio, así que destruir o recrear el contenedor solo afecta a la simulación de AWS.

## Controlador de dominio

La copia prevista es un System State del controlador, tomada con Windows Server Backup dentro de Windows y guardada fuera del repositorio y fuera del volumen que se intenta proteger. La contraseña DSRM necesaria para restaurar ese estado se guarda en un gestor de secretos, no en Git ni en el user data.

No se debe restaurar el snapshot de un controlador como si fuera una máquina cualquiera mientras otro controlador del mismo dominio siguió replicando. Microsoft documenta el riesgo de USN rollback y el identificador de invocación en [Virtualized Deployment Considerations](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/virtual-dc/virtualized-domain-controllers-hyper-v). Un snapshot de EBS puede servir como recuperación de una máquina aislada de laboratorio que sea el único controlador y que no haya vuelto a replicar. No es el procedimiento de recuperación del directorio cuando ya existe más de un controlador.

DC02 no se despliega hasta haber probado la réplica y esta copia. Agregar un segundo controlador sin ensayo de restauración deja al dominio con una sola copia útil.

## Directivas

Antes de modificar una GPO se exporta con `Export-GPO.ps1` a una ruta externa. La vuelta atrás es restaurar esa copia o quitar el vínculo de `Computers/Testing`. Quitar el vínculo no borra el objeto. BitLocker no entra en este procedimiento hasta que exista un lugar definido para las claves de recuperación.

## Laboratorio de AWS

Perder el estado de Terraform del entorno local obliga a reconciliar o a destruir la simulación y aplicarla de nuevo. No hay datos de directorio dentro de ese estado. En AWS, perder el estado es más delicado: hay que evitar un segundo apply que cree otro par de controladores con las mismas IP. Se recupera el estado desde la copia que se haya decidido guardar fuera del repositorio, o se importa cada recurso ya creado. Esta etapa no configuró un backend remoto a propósito, para no abrir una cuenta ni un bucket.

La destrucción segura del laboratorio de pago está en [cost-management.md](cost-management.md). No sustituye a una baja ordenada del dominio.
