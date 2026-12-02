# Pruebas funcionales del directorio simulado

Estas pruebas corren en macOS ARM64 con PowerShell 7.7.0 y Pester 5.7.1. Crean directorios bajo el temporal del sistema y borran al terminar. No levantan LocalStack, no llaman a AWS y no escriben en `config/`.

```bash
make test-ad-functional
```

`make test-powershell` también las incluye, junto con las pruebas anteriores del plan declarativo y de los adaptadores de Windows sustituidos por funciones falsas.

## Escenarios

| Escenario | Qué queda comprobado |
| --- | --- |
| 1. Aprovisionamiento | Init, validación, plan, apply y un segundo plan sin cambios |
| 2. Alta | OU Development, grupo global y usuario `dev.lsoto` |
| 3. Cambio de departamento | El mismo `user:dev.lsoto` pasa a IT sin borrarse |
| 4. Baja | `it.afernandez` queda deshabilitado, sin grupos y presente |
| 5. Equipo | `WS-DEV-01` nace en Workstations, se mueve a Testing y no está unido al dominio |
| 6. Política | `GPO-SEC-LabScreen` se vincula a Testing y no aparece en Workstations |
| 7. Drift | Un cambio de descripción se detecta, se reconcilia y el plan siguiente queda vacío |
| 8. Configuración inválida | Duplicados, OU o grupo inexistente, ciclo, AGDLP, administradores, BitLocker, vínculo fuera de Testing y OU con dependientes |
| 9. Persistencia | Otro proceso de PowerShell lee el mismo `state.json` |
| 10. Seguridad operativa | Plan obsoleto, borrado sin confirmación, objeto no administrado, estado corrupto, reset y bloqueo de escritura |

El perfil `config/profiles/demo` se fusiona en una copia temporal. Conserva las cuatro cuentas originales, deja `hr.tdiaz` deshabilitado y resuelve la membresía transitiva de `DL-Dev-FileShare` hacia `dev.mrios`.

## Resultado que no autoriza

Una suite verde no autoriza a decir que el bosque existe, que Kerberos autentica o que una GPO llegó a un equipo. Esos puntos siguen en la lista pendiente de [testing.md](testing.md).
