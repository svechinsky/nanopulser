FROM ubuntu:16.04

# Enable 32-bit architecture (ISE needs it)
RUN dpkg --add-architecture i386

# Install ISE dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    lib32z1 \
    lib32stdc++6 \
    libc6:i386 \
    libstdc++6:i386 \
    libx11-6 \
    libx11-6:i386 \
    libxext6 \
    libxext6:i386 \
    libxi6 \
    libxi6:i386 \
    libxrandr2 \
    libxrandr2:i386 \
    libxrender1 \
    libxrender1:i386 \
    libxft2 \
    libxft2:i386 \
    libxtst6 \
    libxtst6:i386 \
    libxt6 \
    libxt6:i386 \
    libxcursor1 \
    libxcursor1:i386 \
    libfreetype6 \
    libfreetype6:i386 \
    libfontconfig1 \
    libfontconfig1:i386 \
    libglib2.0-0 \
    libsm6 \
    libice6 \
    libusb-0.1-4 \
    libusb-1.0-0 \
    fxload \
    libncurses5 \
    libncurses5:i386 \
    libgmp3-dev \
    libcanberra-gtk-module \
    locales \
    ca-certificates \
    git \
    gcc \
    make \
    libusb-dev \
    usbutils \
    fxload \
    && rm -rf /var/lib/apt/lists/*

# Build libusb-driver (userspace replacement for windrvr6 kernel module)
RUN git clone https://git.zerfleddert.de/git/usb-driver && \
    cd usb-driver && \
    make && \
    cp libusb-driver.so /usr/lib/libusb-driver.so && \
    cd / && rm -rf usb-driver

# Generate a UTF-8 locale (ISE needs it)
RUN locale-gen en_US.UTF-8
ENV LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# Create Xilinx install directory
RUN mkdir -p /opt/Xilinx

# Entrypoint: source ISE settings, then run the requested tool
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
CMD ["ise"]
