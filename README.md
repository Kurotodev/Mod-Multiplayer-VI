# Mod-Multiplayer-VI

Prototipo comunitario de mundo libre multijugador para GTA VI en Darner. Dos clientes locales entran al mapa desde un perfil sin progreso de campaña. El host valida el punto de aparición, asigna un identificador al jugador y distribuye las altas, bajas, posiciones y orientaciones. Toda la interacción ocurre en el juego.

## Requisitos

- Windows x64, PowerShell 7, Git, Rust mediante rustup y Visual Studio Build Tools con C++ para escritorio y el SDK de Windows.
- Una instalación local compatible con Darner y un perfil ya inicializado en ese juego. El perfil debe tener `darner-settings.txt` y los contenedores de configuración `Player` y `SettingsProfileSettings`.
- La compilación identificada por Darner como **Xbox Series master**, con el BLAKE3 `b99f876b74d4a77f03af5f878223b27bd647b5c35a79d5decd9f716504239e93`. El mod comprueba la versión antes de instalar sus adaptaciones.

El repositorio contiene código fuente y documentación. La instalación del juego, tu perfil, los SDK gráficos y la caché se usan desde rutas locales. [Darner](https://git.gtahub.st/TrustNo1/Darner)

## Compilar

Desde PowerShell, en la raíz del repositorio:

```powershell
pwsh -NoProfile -File .\Build.ps1
```

El script obtiene la revisión `8758f2b32103ee0ffb894b66861fc922b7794788` de Darner en `tools-src/Darner-native-trace`, aplica el parche y compila con el toolchain fijado por Darner. Puedes pasar `-Upstream` con la ruta de una copia Git local que contenga esa revisión.

## Jugar en localhost

Cierra las instancias de Darner que tengas abiertas. Sustituye estas dos rutas por las de tu instalación:

```powershell
$gameRoot = 'D:\Juegos\GTA-VI'
$profileRoot = 'D:\Darner\perfil'
pwsh -NoProfile -File .\multiplayer-native\Start-CharacterTrace.ps1 -GameRoot $gameRoot -ProfileRoot $profileRoot -Visible -FreeWorld -HostLocal -WorldSeconds 0
```

Cuando aparezca el personaje, abre otra terminal en el mismo directorio y ejecuta el cliente con las mismas rutas:

```powershell
$gameRoot = 'D:\Juegos\GTA-VI'
$profileRoot = 'D:\Darner\perfil'
pwsh -NoProfile -File .\multiplayer-native\Start-CharacterTrace.ps1 -GameRoot $gameRoot -ProfileRoot $profileRoot -Visible -FreeWorld -LoopbackPort 36623 -WorldSeconds 0
```

Camina unos pasos para separar los avatares. Ambos empiezan en el mismo punto y usan el mismo modelo y atuendo. Cada cliente usa un perfil de sesión aislado en `multiplayer-native/runs`. Si tu instalación usa SDK gráficos en rutas personalizadas, puedes pasarlas con `-StreamlineDir` y `-FidelityFxDir`.

## Estado de la beta

Se verificaron la entrada de ambos clientes en mundo libre, la aparición de los dos personajes, el movimiento en ambos sentidos y la retirada de una réplica al desconectarse. En una medición local de 193 muestras simultáneas, el error de posición P95 fue de 0,221 m y 0,229 m según el sentido. El error de orientación P95 fue de aproximadamente 23–24°. La baja se aplicó en unos 60 ms desde que la recibió el cliente.

La beta está limitada a dos clientes en la misma máquina y a una zona inicial fija. La posición del personaje propio y la población ambiental se simulan en cada cliente. Quedan pendientes la ropa y las animaciones de red, los vehículos, los NPC y objetos compartidos, la voz y las conexiones desde otros equipos.

- [Arquitectura y pruebas](docs/arquitectura.md)
- [Código del host y protocolo](multiplayer-native)
- [Parche para Darner](patches/darner-multiplayer.patch)

## Licencia

El código del proyecto se distribuye bajo [GPL-3.0-o-posterior](LICENSE). Darner se obtiene por separado y conserva sus avisos de licencia. Este proyecto es independiente de Rockstar Games y de FiveM.
