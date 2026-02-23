#!/bin/bash
set -e

# Source ISE environment
SETTINGS="/opt/Xilinx/14.7/ISE_DS/settings64.sh"
if [ -f "$SETTINGS" ]; then
    source "$SETTINGS" "$(dirname "$SETTINGS")"
else
    echo "ERROR: ISE not installed. Run build.sh first."
    exit 1
fi

# Use libusb-driver instead of windrvr6 kernel module for JTAG cables
export LD_PRELOAD=/usr/lib/libusb-driver.so

DEV=$(lsusb | grep "03fd:0013" | awk '{print "/dev/bus/usb/"$2"/"$4}' | tr -d ':')
if [ -n "$DEV" ]; then
    echo "Loading Platform Cable USB firmware..."
    fxload -t fx2lp -I /opt/Xilinx/14.7/ISE_DS/common/bin/lin64/xusb_xp2.hex -D "$DEV"
    sleep 2
    if lsusb | grep -q "03fd:0008"; then
        echo "Platform Cable USB ready."
    else
        echo "WARNING: Firmware load may have failed."
    fi
fi


# Run the requested tool (default: ise)
exec "$@"
