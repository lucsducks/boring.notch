# Feed de actividad: módulos opcionales

Boring Notch puede mostrar en el notch:

- cuándo tu agente (Claude Code o Codex) **terminó** o **te está esperando**;
- cuánto llevas usado de tus **límites del plan** (sesión y semana);
- **aprobaciones**: Claude Code te pregunta en el notch antes de usar una herramienta, y tú le das *Allow* o *Deny*;
- el estado de tus **pull requests de GitHub** (CI en verde, CI con error, cambios pedidos).

La app no lee nada de tus agentes ni de tus cuentas. Solo mira la carpeta
`~/.local/state/boring-notch-feed`, donde estos módulos dejan archivos JSON pequeños con
estados y porcentajes. Nunca se escriben prompts, respuestas, código ni credenciales.

Cada módulo se instala por separado y se puede quitar cuando quieras.

## 1. Instalar con un clic (recomendado)

1. Abre **Ajustes → Notificaciones → Módulos**.
2. Pulsa **Instalar** en los módulos que quieras, o **Instalar todo lo disponible**.

No hay que elegir carpeta ni tocar archivos: la app ya lee esa carpeta y activa el feed
(y las aprobaciones, si instalas ese módulo). Si a esta Mac le falta algo (Claude Code,
Codex, CodexBar o la CLI de GitHub con sesión iniciada), la fila lo dice y el botón queda
desactivado. **Quitar** deshace el módulo.

La instalación la hace el ayudante interno de Boring Notch, porque la app tiene sandbox y no
puede editar `~/.claude`, `~/.codex` ni los LaunchAgents. El ayudante solo acepta
`install`, `uninstall` y `status` para estos cinco módulos.

## 2. Instalar desde la terminal (opcional)

Los scripts viven en `BoringNotchXPCHelper/AgentFeed/` del repositorio (y dentro de la app,
en el ayudante). Desde esa carpeta:

```sh
./notch-feed install claude-code   # Claude Code: esperando / terminó
./notch-feed install codex         # Codex: turno terminado
./notch-feed install limits        # límites del plan (necesita CodexBar)
./notch-feed install approvals     # aprobar desde el notch (Claude Code)
./notch-feed install github        # tus PR abiertas (necesita gh con sesión iniciada)
./notch-feed status                # qué está instalado
./notch-feed uninstall <módulo>    # quitar uno
```

Antes de cambiar algo, cada comando explica qué hará y te pide confirmación (`--yes` la
omite). Además, hace una copia de respaldo del archivo que toca
(`*.bak-notch-feed-<fecha>`). El script se copia en `~/.local/share/boring-notch-feed/`, y
los hooks apuntan a esa copia.

| Módulo | Qué cambia en tu Mac |
| --- | --- |
| `claude-code` | Agrega 4 hooks a `~/.claude/settings.json` y conserva los tuyos. |
| `codex` | Configura `notify` en `~/.codex/config.toml`. Si ya tenías otro programa en `notify`, sigue funcionando: notch-feed registra el evento y luego lo llama. Al desinstalar, se restaura tu línea original. |
| `limits` | Activa `shareUsageWithCLI` en `~/.config/codexbar/config.json` y crea un LaunchAgent que cada 5 minutos copia los límites desde la caché compartida de CodexBar. |
| `approvals` | Agrega un hook `PermissionRequest` a `~/.claude/settings.json`. |
| `github` | Crea un LaunchAgent que consulta tus PR abiertas cada 5 minutos, en solo lectura. |

### Límites del plan

Los límites salen de [CodexBar](https://github.com/steipete/CodexBar), una app libre (MIT)
que ya sabe leerlos. Instala CodexBar, ábrelo una vez e inicia sesión allí en Claude y
Codex. Al instalar el módulo `limits`, se activa `"shareUsageWithCLI": true` en
`~/.config/codexbar/config.json` (con respaldo). Con eso, CodexBar deja los porcentajes
en `~/Library/Application Support/CodexBar/CLIUsageCache/usage.json`.

El módulo solo lee ese archivo: no inicia consultas, no lee tokens ni cookies y no toca
el navegador. Tampoco copia el correo de la cuenta, los créditos ni los costos.

Si prefieres no activar esa opción, `BORING_NOTCH_LIMITS_USE_CLI=1` usa
`codexbar dashboard`. Ojo: en modo automático, CodexBar puede leer los límites de Claude
desde las cookies de tu navegador.

En Ajustes eliges desde qué porcentaje aparece el aviso en el notch. Por defecto es 80 %.

### Aprobaciones

1. Instala el módulo `approvals`.
2. En la app, activa **Responder solicitudes de aprobación en el notch**.

Cuando Claude Code vaya a pedirte permiso, el notch muestra la herramienta y el comando. Si
el comando es largo, se corta y termina en «…». Tienes 45 segundos para elegir *Allow* o *Deny*.

Si no respondes, si la app está cerrada o si la opción está apagada, **no se aprueba nada**:
Claude Code te muestra su propia pregunta de siempre. Nada se aprueba solo.

Cualquier programa que pueda escribir en la carpeta del feed puede crear una solicitud.
Por eso la carpeta se crea con permisos `700`, solo para tu usuario. Lee bien el comando
antes de aprobar.

## Formato de los archivos (para escribir tus propios módulos)

Un archivo `<id>.json` por elemento. Cada archivo pesa como máximo 4 KB. El `<id>` usa
solo letras, números, `-`, `_` y `.`, y no empieza con punto. La escritura debe ser
atómica: se escribe un temporal y luego se usa `mv`.

```json
{"v":1,"kind":"activity","source":"mi-agente","project":"mi-proyecto","state":"waiting","updatedAt":"2026-12-20T21:00:00Z"}
{"v":1,"kind":"quota","source":"codex","label":"Weekly","usedPercent":87,"resetsAt":"2026-12-22T00:00:00Z","updatedAt":"2026-12-20T21:00:00Z"}
{"v":1,"kind":"approval","source":"mi-agente","project":"mi-proyecto","summary":"Bash: make deploy","expiresAt":"2026-12-20T21:00:45Z","updatedAt":"2026-12-20T21:00:00Z"}
```

- `state` puede ser `running`, `waiting`, `done` o `error`. `waiting` dura 30 minutos en el
  notch; `done` y `error` duran 90 segundos.
- Para responder una aprobación, la app escribe `<id>.decision` con el texto `allow` o `deny`.
  Tu módulo debe aceptar una decisión solo antes de `expiresAt`.
- Mientras las aprobaciones están activas, la app renueva `.boring-notch-approvals` cada
  10 segundos. Si ese archivo tiene más de un minuto, no esperes respuesta.

## Idiomas

La app muestra estos textos en el idioma de tu Mac: español, portugués de Brasil, francés,
alemán, italiano, japonés y chino simplificado. Para otros idiomas usa el inglés. Puedes
elegir el idioma solo para Boring Notch en **Configuración del Sistema → General → Idioma
y región → Aplicaciones**.

El instalador `notch-feed` habla español o inglés, según el primer idioma de tu Mac.
`BORING_NOTCH_LANG=en` o `BORING_NOTCH_LANG=es` lo fijan.

## Requisitos

- macOS 14 o posterior. El script usa solo herramientas del sistema: `sh`, `plutil`,
  `osascript` y `launchctl`.
- Si la app no está firmada con Developer ID, la primera vez ábrela con clic derecho → **Abrir**.
