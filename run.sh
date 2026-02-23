#!/bin/bash
set -euo pipefail

IMAGE="xilinx-ise:14.7"
CONTAINER_NAME="xilinx-ise-run"

# Default tool is ISE Project Navigator
TOOL="${1:-ise}"

# --- Preflight ---
if ! docker image inspect "$IMAGE" &>/dev/null; then
    echo "ERROR: Image '$IMAGE' not found. Run ./build.sh first."
    exit 1
fi

# --- X11 forwarding ---
xhost +local:docker 2>/dev/null || true

# --- Build docker run arguments ---
DOCKER_ARGS=(
    --rm
    --name "$CONTAINER_NAME-$TOOL"

    # X11 forwarding
    -e DISPLAY="$DISPLAY"
    -v /tmp/.X11-unix:/tmp/.X11-unix:rw

    # USB/JTAG passthrough
    --privileged
    -v /dev:/dev

    # Mount current directory as project workspace
    -v "$(pwd):/workspace"
    -w /workspace

    # Persistent ISE settings (window layout, preferences, etc.)
    -v xilinx-ise-settings:/root/.Xilinx
)

echo "Starting $TOOL..."
docker run "${DOCKER_ARGS[@]}" "$IMAGE" "$TOOL"
