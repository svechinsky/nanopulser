#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARBALL="$SCRIPT_DIR/Xilinx_ISE_DS_Lin_14.7_1015_1.tar"
IMAGE_NAME="xilinx-ise"
IMAGE_TAG="14.7"
BASE_IMAGE="$IMAGE_NAME:base"
FINAL_IMAGE="$IMAGE_NAME:$IMAGE_TAG"
CONTAINER_NAME="xilinx-ise-install"
EXTRACT_DIR="$SCRIPT_DIR/.xilinx_extracted"

# --- Preflight checks ---
if [ ! -f "$TARBALL" ]; then
    echo "ERROR: Installer tarball not found: $TARBALL"
    exit 1
fi

if ! command -v docker &>/dev/null; then
    echo "ERROR: docker is not installed or not in PATH"
    exit 1
fi

echo "=== Step 1/4: Building base image (Ubuntu 16.04 + dependencies) ==="
docker build -t "$BASE_IMAGE" "$SCRIPT_DIR"

echo "=== Step 2/4: Extracting installer tarball ==="
if [ -d "$EXTRACT_DIR" ]; then
    echo "  Cleaning previous extraction..."
    rm -rf "$EXTRACT_DIR"
fi
mkdir -p "$EXTRACT_DIR"
echo "  Extracting $(basename "$TARBALL") (~6 GB, this takes a few minutes)..."
tar xf "$TARBALL" -C "$EXTRACT_DIR"

# Find the top-level installer directory (contains xsetup, bin/, lib/, etc.)
INSTALLER_DIR=$(find "$EXTRACT_DIR" -maxdepth 1 -mindepth 1 -type d | head -1)
if [ ! -f "$INSTALLER_DIR/bin/lin64/batchxsetup" ]; then
    echo "ERROR: batchxsetup not found in $INSTALLER_DIR/bin/lin64/"
    rm -rf "$EXTRACT_DIR"
    exit 1
fi
echo "  Installer found at: $INSTALLER_DIR"

echo "=== Step 3/4: Installing ISE inside container ==="
# Remove any leftover install container
docker rm -f "$CONTAINER_NAME" 2>/dev/null || true

docker run \
    -i \
    --name "$CONTAINER_NAME" \
    --entrypoint bash \
    -e TERM=xterm \
    -v "$INSTALLER_DIR:/installer" \
    -v "$SCRIPT_DIR/install_config.txt:/install_config.txt:ro" \
    "$BASE_IMAGE" \
    -c "/installer/bin/lin64/batchxsetup --batch /install_config.txt" \
    < <(yes Y)

echo "=== Step 4/4: Committing installed image ==="
docker commit \
    --change 'ENTRYPOINT ["/entrypoint.sh"]' \
    --change 'CMD ["ise"]' \
    "$CONTAINER_NAME" "$FINAL_IMAGE"
docker rm "$CONTAINER_NAME"

echo "=== Cleanup: Removing extracted installer files ==="
rm -rf "$EXTRACT_DIR"

echo ""
echo "=== Build complete! ==="
echo "  Image: $FINAL_IMAGE"
docker images "$IMAGE_NAME"
echo ""
echo "Run ISE with:  ./run.sh"
echo "Run iMPACT:    ./run.sh impact"
