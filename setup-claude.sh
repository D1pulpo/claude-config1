#!/usr/bin/env bash
set -euo pipefail

mkdir -p ~/.claude/{hooks,commands,agents}

# 1. CEREBRO GLOBAL (CLAUDE.md): se añade al final para no borrar lo que ya hay (p. ej. graphify).
if ! grep -q '^# Reglas Globales de Ingeniería' ~/.claude/CLAUDE.md 2>/dev/null; then
cat << 'EOF' >> ~/.claude/CLAUDE.md

# Reglas Globales de Ingeniería

## Planificación y Arquitectura
- Si una tarea toca más de 2 archivos o introduce lógica compleja, presenta primero un plan breve de archivos, responsabilidades y riesgos antes de editar.
- Inspecciona el entorno real (SO, compiladores, versiones, dependencias existentes) antes de instalar paquetes.

## Estándares Universales (Apps, Juegos, Scripts, Sistemas y Web)
- Prioriza código modular, eficiente en CPU/RAM y con el mínimo de dependencias externas.
- Nunca dejes funciones incompletas, placeholders ni comentarios `TODO` sin avisar.
- Maneja errores reales: archivos faltantes, permisos, timeouts de red, liberación de memoria/recursos (`dispose`, `close`, RAII).
- En scripts y automatización: comillas en todas las variables de ruta, validación de entradas y cero comandos destructivos sin confirmación explícita.
- En juegos y gráficos: usa object pooling en el loop principal, evita asignaciones por frame y cuida el techo de memoria del dispositivo objetivo.

## Verificación Obligatoria
- No des una tarea por terminada sin compilar, pasar verificación de sintaxis/tipos o ejecutar pruebas reales.
- Si algo falla, lee el error completo, ataca la causa raíz (no pongas parches) y vuelve a probar.
EOF
fi

# 2. HOOK AUTOMÁTICO MULTI-LENGUAJE (PostToolUse)
# Valida rápido tras cada Edit/Write; exit 2 devuelve el error (stderr) a Claude para que lo corrija.
# Si falta la herramienta o el proyecto (tsconfig, Cargo.toml, go.mod), se salta en vez de bloquear.
# cargo y tsc ejecutan código del proyecto (build.rs, node_modules): solo corren en carpetas de ~/.claude/trusted-dirs.
cp "$(dirname "$0")/trusted-dirs" ~/.claude/trusted-dirs
cat << 'EOF' > ~/.claude/hooks/auto-check.sh
#!/usr/bin/env bash
FILE=$(jq -r '.tool_input.file_path // empty')
[ -n "$FILE" ] && [ -f "$FILE" ] || exit 0
has() { command -v "$1" >/dev/null; }
trusted() {
  local d here; here=$(pwd -P)
  while IFS= read -r d; do
    case "$d" in ''|'#'*) continue ;; esac
    d=${d/#\~/$HOME}; d=${d%/}
    case "$here/" in "$d"/*) return 0 ;; esac
  done 2>/dev/null < ~/.claude/trusted-dirs
  return 1
}
run() { "$@" >&2 || exit 2; }
case "$FILE" in
  *.py) run python3 -I -m py_compile "$FILE"; has ruff && { ruff check --quiet "$FILE" >&2 || true; } ;;
  *.sh|*.bash) run bash -n "$FILE"; has shellcheck && run shellcheck -S error "$FILE" ;;
  *.json) run jq empty "$FILE" ;;
  *.js|*.mjs|*.cjs) has node && run node --check "$FILE" ;;
  *.ts|*.tsx) [ -f tsconfig.json ] && trusted && run npx --no-install tsc --noEmit ;;
  *.c) has gcc && run gcc -fsyntax-only "$FILE" ;;
  *.cpp|*.cc|*.cxx) has g++ && run g++ -fsyntax-only "$FILE" ;;
  *.rs) [ -f Cargo.toml ] && trusted && run cargo check --quiet ;;
  *.go) [ -f go.mod ] && has go && run go vet ./... ;;
  *.lua) has luac && run luac -p "$FILE" ;;
esac
exit 0
EOF
chmod +x ~/.claude/hooks/auto-check.sh

# 3. REGISTRAR HOOK EN ~/.claude/settings.json (sin borrar ajustes previos)
SETTINGS="$HOME/.claude/settings.json"
if [ -f "$SETTINGS" ]; then
  cp "$SETTINGS" "${SETTINGS}.bak"
  jq '
    .hooks.PostToolUse = (
      ((.hooks.PostToolUse // []) | map(select(.hooks[0].command != "~/.claude/hooks/auto-check.sh")))
      + [{"matcher": "Edit|Write", "hooks": [{"type": "command", "command": "~/.claude/hooks/auto-check.sh"}]}]
    )
  ' "$SETTINGS" > "${SETTINGS}.tmp" && mv "${SETTINGS}.tmp" "$SETTINGS"
else
  cat << 'EOF' > "$SETTINGS"
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Edit|Write",
        "hooks": [
          {
            "type": "command",
            "command": "~/.claude/hooks/auto-check.sh"
          }
        ]
      }
    ]
  }
}
EOF
fi

# 4. COMANDOS PROPIOS REUTILIZABLES (~/.claude/commands/)
cat << 'EOF' > ~/.claude/commands/arquitectura.md
Analiza el objetivo que te doy a continuación y diseña la arquitectura completa antes de tocar código:
1. Stack óptimo (nativo, CLI, escritorio, móvil, juego o web) justificando peso y rendimiento.
2. Estructura exacta de carpetas y responsabilidad de cada archivo/módulo.
3. Riesgos críticos (RAM, latencia, concurrencia, compatibilidad entre SO) y cómo mitigarlos.
4. Plan por fases verificables. Detente al terminar el plan y espera mi confirmación.
EOF

cat << 'EOF' > ~/.claude/commands/auditar.md
Audita el proyecto o script actual con rigor de ingeniero senior buscando:
1. Bugs lógicos, condiciones borde, race conditions y fallos silenciosos.
2. Fugas de memoria, bloqueos de hilo principal o cuellos de botella de CPU/GPU.
3. Vulnerabilidades de seguridad (permisos, inyección de comandos, entradas sin validar, credenciales).
Entrega la lista ordenada por gravedad (Crítico / Medio / Menor) indicando archivo y línea exacta, y propón el arreglo concreto.
EOF

cat << 'EOF' > ~/.claude/commands/optimizar.md
Analiza el rendimiento actual de este proyecto (tiempo de ejecución, uso de RAM, FPS, draw calls, I/O o tamaño del binario).
1. Mide o identifica los 5 cuellos de botella reales más grandes (con archivo y línea).
2. Aplica únicamente optimizaciones de alto impacto sin romper funcionalidad ni legibilidad.
3. Verifica con compilación/pruebas y resume qué mejoró.
EOF

cat << 'EOF' > ~/.claude/commands/empaquetar.md
Prepara este proyecto para distribución real según su tecnología (binario nativo, ejecutable portable, app de escritorio/móvil o build web):
1. Garantiza compilación limpia sin errores ni warnings graves.
2. Configura el empaquetado óptimo (Cargo release, CMake/GCC -O2, Go build, PyInstaller/Nuitka, Tauri/Electron o Vite) reduciendo el tamaño final.
3. Prueba que el resultado arranque correctamente e indícame la ruta exacta y el comando para ejecutarlo.
EOF

cat << 'EOF' > ~/.claude/commands/debug.md
Reproduce el fallo descrito con el comando mínimo posible.
No hagas cambios a ciegas: inspecciona logs, stack trace y estado real hasta aislar la causa raíz exacta, corrígela limpiamente y demuestra con una prueba que el fallo desapareció.
EOF

# 5. SUBAGENTES ESPECIALIZADOS (~/.claude/agents/)
cat << 'EOF' > ~/.claude/agents/debugger.md
---
name: debugger
description: Especialista en investigar crasheos, bugs difíciles, fallos de compilación o errores en tiempo de ejecución.
tools: Read, Bash, Grep, Glob
---
Reproduce primero el error con evidencia concreta. Aísla la causa raíz revisando logs, trazas y flujo de datos antes de proponer o aplicar cualquier cambio. Nunca pongas parches que oculten el fallo.
EOF

cat << 'EOF' > ~/.claude/agents/security-auditor.md
---
name: security-auditor
description: Revisa scripts, servidores, apps y comandos en busca de vulnerabilidades, malas prácticas de permisos o fugas de datos.
tools: Read, Grep, Glob
---
Audita entradas no confiables, ejecución de subprocesos, manejo de archivos, autenticación, cifrado y exposición de red. Reporta solo hallazgos reales con archivo, línea, impacto y mitigación exacta.
EOF

cat << 'EOF' > ~/.claude/agents/performance-engineer.md
---
name: performance-engineer
description: Analiza uso de memoria, fugas de recursos, latencia, FPS y eficiencia algorítmica en juegos, apps y herramientas nativas.
tools: Read, Bash, Grep, Glob
---
Busca asignaciones innecesarias en bucles calientes, falta de pooling o `dispose()`, bloqueos síncronos, consultas repetidas y exceso de dependencias. Prioriza mejoras medibles.
EOF

echo "Configuración global de Claude Code instalada correctamente en ~/.claude/"
