#!/usr/bin/env bash
# start-on-demand.sh — run an application with the Vulkan LLM service gated
#
# Starts llama-gemma4.service (or whatever SERVICE is), waits for it to be
# healthy on PORT, runs your APP, and traps any exit (Ctrl+C, crash, normal
# end) to stop the service so Vulkan doesn't keep running on the display iGPU
# after your app exits.
#
# Environment variables:
#   SERVICE   — systemd user unit to start/stop (default: llama-gemma4.service)
#   PORT      — port to health-check (default: 8081)
#   ENDPOINT  — health endpoint path (default: /health)
#   TIMEOUT_S — seconds to wait for health (default: 30)
#
# Usage:
#   ./start-on-demand.sh your-app [args...]
#
# Example:
#   ./start-on-demand.sh python3 my_voice_loop.py

set -euo pipefail

SERVICE="${SERVICE:-llama-gemma4.service}"
PORT="${PORT:-8081}"
ENDPOINT="${ENDPOINT:-/health}"
TIMEOUT_S="${TIMEOUT_S:-30}"

if [ "$#" -lt 1 ]; then
    echo "Usage: $0 <command> [args...]"
    echo "  Starts $SERVICE, runs <command>, stops $SERVICE on any exit."
    exit 2
fi

echo "Starting $SERVICE (Vulkan LLM service)..."
systemctl --user start "$SERVICE"

# Ensure we stop the service no matter how we exit
trap 'echo ""; echo "Stopping $SERVICE..."; systemctl --user stop "$SERVICE"' EXIT INT TERM

# Wait for health
for i in $(seq 1 "$TIMEOUT_S"); do
    if curl -sf -m 1 "http://127.0.0.1:$PORT$ENDPOINT" >/dev/null 2>&1; then
        echo "$SERVICE is ready."
        break
    fi
    if [ "$i" -eq "$TIMEOUT_S" ]; then
        echo "WARNING: $SERVICE did not become healthy within ${TIMEOUT_S}s; starting app anyway."
    fi
    sleep 1
done

# Run the user's app
exec "$@"
