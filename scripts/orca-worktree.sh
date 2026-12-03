#!/usr/bin/env bash
# Ciclo de vida de worktrees paralelos en Orca para UDG+ · Cartera web (freewallet).
# Garantiza puertos únicos en 5200-5299, dependencias aisladas vía pnpm store y limpieza total al archivar.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT/.orca-worktree.env"
PID_FILE="$ROOT/.orca-worktree.pid"
PORT_MIN=5200
PORT_MAX=5299

pick_free_port() {
  python3 - "$1" "$PORT_MIN" "$PORT_MAX" <<'PY'
import hashlib, socket, sys
seed, pmin, pmax = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
span = pmax - pmin + 1
start = int(hashlib.sha256(seed.encode()).hexdigest()[:8], 16) % span
for offset in range(span):
    port = pmin + ((start + offset) % span)
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            s.bind(("127.0.0.1", port))
            print(port)
            sys.exit(0)
        except OSError:
            continue
sys.exit("No free port available in range")
PY
}

cmd="${1:-setup}"
case "$cmd" in
  setup)
    cd "$ROOT"
    workspace_name="${ORCA_WORKSPACE_NAME:-$(basename "$ROOT")}"
    if [ -f "$ENV_FILE" ]; then
      # Reutilizar puerto si el worktree ya tenía uno libre; si chocó, reasignar
      # shellcheck disable=SC1090
      source "$ENV_FILE"
    fi
    port="$(pick_free_port "$workspace_name")"
    cat > "$ENV_FILE" <<EOF
ORCA_WORKSPACE_NAME="$workspace_name"
VITE_PORT="$port"
VITE_APP_NAME="Cartera UDGPlus"
VITE_APP_THEME="udg"
EOF

    if [ ! -d "$ROOT/node_modules" ]; then
      pnpm install --frozen-lockfile --prefer-offline
    fi
    if [ ! -d "$ROOT/public/js" ] || [ -z "$(ls -A "$ROOT/public/js" 2>/dev/null || true)" ]; then
      pnpm run prepare
    fi

    echo "============================================================"
    echo "UDG+ · Cartera web lista en worktree: $workspace_name"
    echo "URL local aislada: http://127.0.0.1:$port"
    echo "============================================================"
    ;;

  dev)
    cd "$ROOT"
    for _ in $(seq 1 60); do
      [ -f "$ENV_FILE" ] && [ -d "$ROOT/node_modules" ] && break
      sleep 0.5
    done
    if [ ! -f "$ENV_FILE" ]; then
      bash "$0" setup
    fi
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    export VITE_APP_NAME="${VITE_APP_NAME:-Cartera UDGPlus}"
    export VITE_APP_THEME="${VITE_APP_THEME:-udg}"
    echo "$$" > "$PID_FILE"
    trap 'rm -f "$PID_FILE"' EXIT
    echo "Iniciando Vite (UDG+ · Cartera web) en http://127.0.0.1:$VITE_PORT ..."
    exec pnpm exec vite --host 127.0.0.1 --port "$VITE_PORT" --strictPort --cors
    ;;

  archive)
    if [ -f "$PID_FILE" ]; then
      pid="$(cat "$PID_FILE" 2>/dev/null || true)"
      if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        sleep 0.5
        kill -9 "$pid" 2>/dev/null || true
      fi
    fi
    # Matar cualquier proceso residual de Vite ligado exactamente a este directorio de worktree
    pkill -f "vite.*$ROOT" 2>/dev/null || true
    rm -f "$ENV_FILE" "$PID_FILE"
    echo "Worktree limpiado (UDG+ · Cartera web): procesos y archivos temporales eliminados."
    ;;

  *)
    echo "Uso: $0 {setup|dev|archive}" >&2
    exit 1
    ;;
esac
