#!/bin/bash
# Sets up (or repairs/updates) a separate Python environment for one v5
# engine whose runtime must not share the MLX venv (heavy PyTorch stacks):
#   kitten  — Kitten TTS 2 (kittenml, ONNX Runtime on the CPU)
#   kikiri  — kikiri-de (kikiri-de-inference + mideki G2P, PyTorch/MPS)
# Needs Python 3.10–3.13.
#
# Usage: setup_sidecar_env.sh <target-dir> <kitten|kikiri>

set -euo pipefail

TARGET_DIR="${1:?Usage: setup_sidecar_env.sh <target-dir> <kitten|kikiri>}"
PROFILE="${2:?Usage: setup_sidecar_env.sh <target-dir> <kitten|kikiri>}"
mkdir -p "$TARGET_DIR"

MIN_MINOR=10

echo "STEP Suche nach einer Python-Installation (3.$MIN_MINOR–3.13) …"

PYTHON_BIN=""
for candidate in \
    "${APP_RUNTIME_PYTHON:-}" \
    "$HOME/Library/Application Support/AudiobookForge/runtime/python/bin/python3" \
    /opt/homebrew/bin/python3.12 \
    /opt/homebrew/bin/python3.13 \
    /opt/homebrew/bin/python3.11 \
    /opt/homebrew/opt/python@3.12/bin/python3.12 \
    /opt/homebrew/opt/python@3.13/bin/python3.13 \
    /opt/homebrew/opt/python@3.11/bin/python3.11 \
    /usr/local/bin/python3.12 \
    /usr/local/bin/python3.11 \
    "$(command -v python3.12 || true)" \
    "$(command -v python3 || true)"
do
    if [ -n "$candidate" ] && [ -x "$candidate" ] && "$candidate" -c "import sys; sys.exit(0 if (3, $MIN_MINOR) <= sys.version_info[:2] <= (3, 13) else 1)" 2>/dev/null; then
        PYTHON_BIN="$candidate"
        break
    fi
done

# No suitable Python: let uv (if installed) provide a managed 3.12 inside
# the app's own runtime folder.
if [ -z "$PYTHON_BIN" ]; then
    UV_BIN="$(command -v uv || true)"
    [ -z "$UV_BIN" ] && [ -x "$HOME/.local/bin/uv" ] && UV_BIN="$HOME/.local/bin/uv"
    if [ -n "$UV_BIN" ]; then
        RUNTIME_DIR="$(dirname "$TARGET_DIR")/runtime/uv-python"
        echo "STEP Lade Python 3.12 über uv nach $RUNTIME_DIR …"
        UV_PYTHON_INSTALL_DIR="$RUNTIME_DIR" "$UV_BIN" python install 3.12 >/dev/null 2>&1 || true
        PYTHON_BIN="$(UV_PYTHON_INSTALL_DIR="$RUNTIME_DIR" "$UV_BIN" python find 3.12 2>/dev/null || true)"
    fi
fi

if [ -z "$PYTHON_BIN" ]; then
    echo "ERROR Diese Engine braucht Python 3.$MIN_MINOR bis 3.13. Bitte installieren: brew install python@3.12"
    exit 1
fi

echo "STEP Verwende Python: $PYTHON_BIN ($($PYTHON_BIN --version 2>&1))"

VENV_DIR="$TARGET_DIR/.venv"
if [ ! -x "$VENV_DIR/bin/python" ]; then
    echo "STEP Erstelle virtuelle Umgebung unter $VENV_DIR ..."
    rm -rf "$VENV_DIR"
    "$PYTHON_BIN" -m venv "$VENV_DIR"
else
    echo "STEP Virtuelle Umgebung existiert bereits, wird wiederverwendet."
fi

echo "STEP Aktualisiere pip ..."
"$VENV_DIR/bin/pip" install --upgrade pip -q

case "$PROFILE" in
    kitten)
        echo "STEP Installiere Kitten TTS 2 (kittenml, ONNX Runtime) ..."
        "$VENV_DIR/bin/pip" install -q -U "kittenml==0.9.9" soundfile
        "$VENV_DIR/bin/python" -I -c "import kittenml, onnxruntime; print('STEP kittenml bereit, onnxruntime', onnxruntime.__version__)"
        ;;
    kikiri)
        if ! command -v git >/dev/null 2>&1; then
            echo "ERROR kikiri-de braucht git (für den Aussprache-Baustein mideki). Bitte installieren: xcode-select --install"
            exit 1
        fi
        echo "STEP Installiere kikiri-de mit PyTorch (Metal) und mideki ..."
        # Pinned to the v0.8.0 commit; mideki is pinned by the package itself.
        KIKIRI_PKG="kikiri-de-inference @ git+https://github.com/ichDaheim/kikiri-german-inference.git@7c7c1a892fe6fbeea7e97f785b16a41610631093"
        "$VENV_DIR/bin/pip" install -q -U torch soundfile "$KIKIRI_PKG"
        "$VENV_DIR/bin/python" -I -c "import kikiri_de, torch; print('STEP kikiri-de bereit, torch', torch.__version__, 'MPS', torch.backends.mps.is_available())"
        # Self-test of the German G2P (espeak-ng, incl. the short data path workaround).
        if ! "$VENV_DIR/bin/python" -I "$(dirname "$0")/kikiri_bridge.py" --selftest; then
            echo "ERROR Der deutsche Aussprache-Baustein (espeak-ng) startet nicht."
            exit 1
        fi
        echo "STEP Aussprache-Selbsttest bestanden."
        ;;
    *)
        echo "ERROR Unbekanntes Profil: $PROFILE"
        exit 1
        ;;
esac

echo "DONE Laufzeit ($PROFILE) ist einsatzbereit."
