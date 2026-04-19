#!/usr/bin/env bash
# build-llama.sh — clone and build llama.cpp with Vulkan support
#
# Usage:
#   ./build-llama.sh              # clones to ~/llama.cpp and builds
#   ./build-llama.sh /opt/src     # clones to /opt/src/llama.cpp
#
# Assumes Vulkan dev packages are installed. See README.md prerequisites.

set -euo pipefail

SRC_BASE="${1:-$HOME}"
REPO_DIR="$SRC_BASE/llama.cpp"

if [ ! -d "$REPO_DIR" ]; then
    echo "Cloning llama.cpp to $REPO_DIR..."
    git clone https://github.com/ggml-org/llama.cpp.git "$REPO_DIR"
else
    echo "Using existing $REPO_DIR (run: git pull to update)."
fi

cd "$REPO_DIR"

echo "Configuring with Vulkan enabled..."
cmake -B build -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON

echo "Building (this takes about 10-15 minutes on old hardware)..."
cmake --build build --config Release -j"$(nproc)"

if [ -x "$REPO_DIR/build/bin/llama-server" ]; then
    echo ""
    echo "✓ Build complete."
    echo "  Binary: $REPO_DIR/build/bin/llama-server"
    echo ""
    echo "Next steps:"
    echo "  1. Download a GGUF model to ~/models/"
    echo "  2. Test with: $REPO_DIR/build/bin/llama-server -m <path-to-model> -ngl 99 --port 8081"
    echo ""
    echo "Look for 'Vulkan0: AMD Radeon ...' in the startup log to confirm GPU use."
else
    echo "✗ Build did not produce llama-server. Check output above."
    exit 1
fi
