# Arquitectura

```mermaid
flowchart LR
    P[Perfil aislado] --> C1[Cliente Darner 1]
    P --> C2[Cliente Darner 2]
    C1 <-->|TCP y UDP por loopback| H[Host Rust]
    C2 <-->|TCP y UDP por loopback| H
    H --> R[IDs, aparición, bajas y estado de réplicas]
```

| Ruta | Función |
| --- | --- |
| `Build.ps1` | Obtiene la revisión compatible, aplica el parche y compila Darner. |
| `patches/darner-multiplayer.patch` | Integra el arranque de mundo libre, los adaptadores nativos del cliente y las trazas. |
| `multiplayer-native/Start-CharacterTrace.ps1` | Crea el perfil aislado, prepara las rutas y arranca el cliente y, cuando corresponde, el host. |
| `multiplayer-native/replica-relay.rs` | Proceso independiente que asigna entidades y distribuye los estados. |
| `multiplayer-native/replica-wire.rs` | Mensajes de control TCP y de estado UDP. |
| `multiplayer-native/replica-motion.rs` | Orden de muestras e interpolación de réplicas. |
| `tests/` | Prueba de protocolo en localhost y herramientas de validación de capturas. |

## Arranque

El cliente monta el terreno, omite en memoria los datos que activan el prólogo y espera al personaje local. Después deja que el motor reactive su renderizador habitual y ejecuta el fundido de entrada. Cuando el mundo es visible, usa la posición inicial enviada por el host. El host valida la primera posición antes de anunciar la entidad al otro cliente.

## Red

TCP mantiene el ciclo de vida de la sesión y comunica el punto de entrada. UDP distribuye posiciones y orientaciones recientes. Los clientes envían al host y reciben del host. Este prototipo escucha en `127.0.0.1`.

## Pruebas

El protocolo se puede probar sin abrir el juego. Ejecuta estos comandos desde la raíz con Rust y Python 3:

```powershell
New-Item -ItemType Directory -Force .\target | Out-Null
rustc --edition 2024 -O .\multiplayer-native\replica-relay.rs -o .\target\replica-relay.exe
python .\tests\test-replica-server.py (Resolve-Path .\target\replica-relay.exe)
```

`Test-ReplicaSync.ps1` usa trazas de dos clientes que se han movido y girado. `measure-peer-sync.py` compara las poses simultáneas del jugador y su réplica para medir el error observado. Las trazas de cada ejecución quedan en `multiplayer-native/runs` y se mantienen fuera del repositorio.
