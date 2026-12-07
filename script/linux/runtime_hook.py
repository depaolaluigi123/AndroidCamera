"""PyInstaller runtime hook of the Linux build: runs before main.py."""
import os
import sys
from pathlib import Path

# The launcher points LD_LIBRARY_PATH at the bundled libraries. This process
# has already read it, but the system programs it starts (ffmpeg, v4l2-ctl,
# curl, fuser, adb, sudo...) must use the system libraries they were built for.
original = os.environ.pop("LD_LIBRARY_PATH_ORIG", None)
if original is None:
    os.environ.pop("LD_LIBRARY_PATH", None)
else:
    os.environ["LD_LIBRARY_PATH"] = original

# The prebuilt USB driver is bundled next to the libraries.
os.environ.setdefault("ACUS_DRIVER", os.path.join(sys._MEIPASS, "acus_driver"))

# The application folder (and an AppImage) is read-only: adb is downloaded
# into a per-user folder.
data_home = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
os.environ.setdefault("ANDROIDCAMERA_ADB_DIR", os.path.join(data_home, "AndroidCamera", "bin"))

# The launcher chooses the .env file; when the binary is started directly, use
# the one next to it.
os.environ.setdefault("ANDROIDCAMERA_ENV_FILE", str(Path(sys.executable).parent / ".env"))

# The OpenSSL of some builds looks for its certificates in a folder of the build
# system: point it at the system's CA bundle (used for the adb download).
if not os.environ.get("SSL_CERT_FILE"):
    for bundle in ("/etc/ssl/certs/ca-certificates.crt",
                   "/etc/pki/tls/certs/ca-bundle.crt",
                   "/etc/ssl/ca-bundle.pem",
                   "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem",
                   "/etc/ssl/cert.pem"):
        if os.path.isfile(bundle):
            os.environ["SSL_CERT_FILE"] = bundle
            break
