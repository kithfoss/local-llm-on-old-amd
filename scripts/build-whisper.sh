#!/usr/bin/env bash
# build-whisper.sh — clone and build whisper.cpp with Vulkan support
#
# Usage:
#   ./build-whisper.sh             # clones to ~/whisper.cpp, builds, downloads base.en model
#   ./build-whisper.sh /opt/src    # clones to /opt/src/whisper.cpp
#
# Assumes Vulkan dev packages are installed.

set -euo pipefail

SRC_BASE="${1:-$HOME}"
REPO_DIR="$SRC_BASE/whisper.cpp"
MODEL_SIZE="${WHISPER_MODEL:-base.en}"

if [ ! -d "$REPO_DIR" ]; then
    echo "Cloning whisper.cpp to $REPO_DIR..."
    git clone https://github.com/ggerganov/whisper.cpp.git "$REPO_DIR"
else
    echo "Using existing $REPO_DIR (run: git pull to update)."
fi

cd "$REPO_DIR"

echo "Configuring with Vulkan enabled..."
cmake -B build -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON

echo "Building..."
cmake --build build --config Release -j"$(nproc)"

if [ ! -x "$REPO_DIR/build/bin/whisper-server" ]; then
    echo "✗ Build did not produce whisper-server."
    exit 1
fi

echo ""
echo "Downloading $MODEL_SIZE model (set WHISPER_MODEL=small.en or similar to override)..."
bash "$REPO_DIR/models/download-ggml-model.sh" "$MODEL_SIZE"

echo ""
echo "✓ Build complete."
echo "  Binary:  $REPO_DIR/build/bin/whisper-server"
echo "  Model:   $REPO_DIR/models/ggml-$MODEL_SIZE.bin"
echo ""
echo "Test with:"
echo "  $REPO_DIR/build/bin/whisper-server -m $REPO_DIR/models/ggml-$MODEL_SIZE.bin --port 8082 --host 127.0.0.1 -l en"
