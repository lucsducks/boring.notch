# Feed de actividad: módulos opcionales

Boring Notch puede mostrar en el notch:

- cuándo tu agente (Claude Code o Codex) **terminó** o **te está esperando**;
- cuánto llevas usado de tus **límites del plan** (sesión y semana);
- **aprobaciones**: Claude Code te pregunta en el notch antes de usar una herramienta, y tú le das *Allow* o *Deny*;
- el estado de tus **pull requests de GitHub** (CI en verde, CI con error, cambios pedidos).

La app no lee nada de tus agentes ni de tus cuentas. Solo mira una carpeta que tú eliges,
donde estos módulos dejan archivos JSON pequeños con estados y porcentajes. Nunca se
escriben prompts, respuestas, código ni credenciales.

Cada módulo se instala por separado y se puede quitar cuando quieras.

## 1. Activar el feed en la app

1. Abre **Ajustes → Notificaciones → Activity feed**.
2. Activa **Show coding agents in the notch**.
3. Elige la carpeta `~/.local/state/boring-notch-feed`. Si no existe, el primer módulo que instales la crea.

## 2. Instalar módulos

Desde esta carpeta del repositorio:

```sh
./notch-feed install claude-code   # Claude Code: esperando / terminó
./notch-feed install codex         # Codex: turno terminado
./notch-feed install limits        # límites del plan (necesita CodexBar)
./notch-feed install approvals     # aprobar desde el notch (Claude Code)
./notch-feed install github        # tus PR abiertas (necesita gh con sesión iniciada)
./notch-feed status                # qué está instalado
./notch-feed uninstall <módulo>    # quitar uno
```

Antes de cambiar algo, cada comando explica qué hará y te pide confirmación. Además, hace
una copia de respaldo del archivo que toca (`*.bak-notch-feed-<fecha>`). El script se
copia en `~/.local/share/boring-notch-feed/`, y los hooks apuntan a esa copia.

| Módulo | Qué cambia en tu Mac |
| --- | --- |
| `claude-code` | Agrega 4 hooks a `~/.claude/settings.json` y conserva los tuyos. |
| `codex` | Configura `notify` en `~/.codex/config.toml`. Si ya tenías otro programa en `notify`, sigue funcionando: notch-feed registra el evento y luego lo llama. Al desinstalar, se restaura tu línea original. |
| `limits` | Crea un LaunchAgent que corre `codexbar dashboard` cada 10 minutos. |
| `approvals` | Agrega un hook `PermissionRequest` a `~/.claude/settings.json`. |
| `github` | Crea un LaunchAgent que consulta tus PR abiertas cada 5 minutos, en solo lectura. |

### Límites del plan

Los límites salen de [CodexBar](https://github.com/steipete/CodexBar), una app libre (MIT)
que ya sabe leerlos. Instala CodexBar, inicia sesión allí en Claude y Codex, y luego instala
el módulo `limits`.

El módulo no lee tokens ni cookies: solo convierte lo que imprime CodexBar. Además, quita
el correo de la cuenta, los créditos y los costos.

En Ajustes eliges desde qué porcentaje aparece el aviso en el notch. Por defecto es 80 %.

### Aprobaciones

1. Instala el módulo `approvals`.
2. En la app, activa **Answer approval requests in the notch**.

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

## Requisitos

- macOS 14 o posterior. El script usa solo herramientas del sistema: `sh`, `plutil`,
  `osascript` y `launchctl`.
- Si la app no está firmada con Developer ID, la primera vez ábrela con clic derecho → **Abrir**.
