AndroidCamera - standalone Linux build
======================================

Start the application:

    ./Android-Camera

Python, Tk, Pillow and the USB driver (acus_driver) are included. Install the
other system packages once (Debian/Ubuntu):

    sudo apt install v4l2loopback-dkms v4l2loopback-utils v4l-utils ffmpeg curl psmisc linux-headers-$(uname -r)

adb is not needed: it is downloaded automatically into
~/.local/share/AndroidCamera/bin when missing.

At startup the program loads the v4l2loopback kernel module with V4L2_SLOTS
slots (one per phone), which needs administrator rights: it asks for the
password in the terminal (sudo) or, when started from the desktop, with a
polkit dialog. If the module already has enough slots, nothing is asked.

Settings (.env)
---------------

The settings (V4L2_SLOTS, ACUS_MAX_RETRIES, SUBNET_SCAN_MAX_CONCURRENT) are in
the .env file next to the program. In the AppImage, which is read-only, they
are in ~/.config/AndroidCamera/.env, created from the default one on the first
start.

AppImage
--------

The same application is also available as a single .AppImage file: make it
executable (chmod +x) and start it. It needs FUSE, which desktop distributions
normally have (package fuse3, or libfuse2 on older ones). Without FUSE, start it
with:

    APPIMAGE_EXTRACT_AND_RUN=1 ./Android-Camera-linux-x86_64.AppImage
