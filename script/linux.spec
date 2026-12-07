import os
from pathlib import Path

from PyInstaller.utils.hooks import collect_submodules

root = Path(SPECPATH).parent
name = "Android-Camera"
profile = os.environ.get("BUILD_PROFILE", "standard")

binaries = [
    # Built by script/linux/container*.sh
    (str(root / f"build/linux-{profile}/acus_driver"), "."),
]

analysis = Analysis(
    [str(root / "script/linux/main.py")],
    binaries=binaries,
    # The GUI is a plain package, but include every module in case one is
    # imported by name at run time. PIL._tkinter_finder is imported from C by
    # _imagingtk, so PyInstaller cannot see it (the In-app preview needs it).
    hiddenimports=collect_submodules("android_camera_gui") + ["PIL._tkinter_finder"],
    pathex=[str(root / "AndroidCameraLinuxGui")],
    runtime_hooks=[str(root / "script/linux/runtime_hook.py")],
)

# Use the system's font and zlib libraries: they must match its configuration.
# In particular, CentOS 7 ships zlib 1.2.7, while a newer system libpng needs
# 1.2.9 or later, so bundling the old libz breaks Tk on modern systems.
analysis.binaries = [entry for entry in analysis.binaries
                     if not entry[0].startswith(("libfontconfig.so", "libfreetype.so", "libz.so"))]

# These features are optional for source installs but required in the app.
collected = {entry[0] for entry in analysis.binaries + analysis.datas}
for pattern in ("acus_driver", "PIL/_imaging*.so", "PIL/_imagingtk*.so", "_tkinter*.so"):
    if not any(Path(path).match(pattern) for path in collected):
        raise SystemExit(f"Missing bundle dependency matching {pattern}")
if "PIL._tkinter_finder" not in {entry[0] for entry in analysis.pure}:
    raise SystemExit("Missing bundle dependency PIL._tkinter_finder")

exe = EXE(
    PYZ(analysis.pure), analysis.scripts, [],
    exclude_binaries=True, name="android-camera-gui", console=False,
)
# The folder is named after the app; the user-facing launcher (Android-Camera)
# is copied into it by the container script.
COLLECT(exe, analysis.binaries, analysis.datas, name=name)
