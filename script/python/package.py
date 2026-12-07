#!/usr/bin/env python3
"""Create dist/Android-Camera-python.zip.

The archive holds only what is needed to run the Linux GUI from source
(run-linux-gui.sh creates the virtual environment): the GUI, the USB driver
sources it builds, the install and launch scripts and the .env settings, plus
the two simplified READMEs. Standard library only.
"""
import sys
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOP = "AndroidCamera"
OUT = ROOT / "dist" / "Android-Camera-python.zip"

EXECUTABLE = {"run-linux-gui.sh", "install-deps.sh",
              "AndroidCameraLinuxGui/run.sh"}
FILE_MODE = 0o100644 << 16
EXEC_MODE = 0o100755 << 16
DIR_MODE = (0o40755 << 16) | 0x10


def collect():
    """Return (files, dirs): files = {archive path: source}, dirs = set."""
    files = {}
    for name in (".env", "run-linux-gui.sh", "install-deps.sh",
                 "AndroidCameraLinuxGui/run.sh",
                 "AndroidCameraLinuxGui/requirements.txt",
                 "AndroidCameraUsbDriver/Makefile"):
        files[name] = ROOT / name
    for src in (ROOT / "AndroidCameraLinuxGui" / "android_camera_gui").rglob("*.py"):
        rel = src.relative_to(ROOT)
        if "__pycache__" in rel.parts or "bin" in rel.parts:
            continue
        files[rel.as_posix()] = src
    for sub, pattern in (("include", "*.h"), ("src", "*.c")):
        for src in (ROOT / "AndroidCameraUsbDriver" / sub).glob(pattern):
            files[src.relative_to(ROOT).as_posix()] = src
    files["README.md"] = ROOT / "script" / "python" / "README.md"
    files["README-IT.md"] = ROOT / "script" / "python" / "README-IT.md"

    missing = [str(p) for p in files.values() if not p.is_file()]
    if missing:
        sys.exit("Error: missing files:\n  " + "\n  ".join(missing))

    dirs = set()
    for rel in files:
        parent = Path(rel).parent
        while parent != Path("."):
            dirs.add(parent.as_posix())
            parent = parent.parent
    return files, dirs


def date_time(path):
    t = time.localtime(path.stat().st_mtime)[:6]
    return t if t[0] >= 1980 else (1980, 1, 1, 0, 0, 0)


def main():
    files, dirs = collect()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    if OUT.exists():
        OUT.unlink()

    entries = [(d + "/", None) for d in dirs] + list(files.items())
    entries.sort(key=lambda e: e[0])
    with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED) as zf:
        zi = zipfile.ZipInfo(TOP + "/", (1980, 1, 1, 0, 0, 0))
        zi.create_system = 3
        zi.external_attr = DIR_MODE
        zf.writestr(zi, b"")
        for rel, src in entries:
            if src is None:
                zi = zipfile.ZipInfo(f"{TOP}/{rel}", (1980, 1, 1, 0, 0, 0))
                zi.external_attr = DIR_MODE
                zi.create_system = 3
                zf.writestr(zi, b"")
                continue
            zi = zipfile.ZipInfo(f"{TOP}/{rel}", date_time(src))
            zi.create_system = 3
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = EXEC_MODE if rel in EXECUTABLE else FILE_MODE
            zf.writestr(zi, src.read_bytes())
    print(OUT)


if __name__ == "__main__":
    main()
