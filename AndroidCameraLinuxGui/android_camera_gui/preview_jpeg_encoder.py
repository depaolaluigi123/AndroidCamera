"""
I420 helpers for the preview paths.

- :func:`i420_to_image` turns one planar I420 frame into an RGB Pillow image
  (used by the in-app preview window for raw YUV streams).
- :func:`encode_i420_as_jpeg` is used by the ACUS preview proxy when the phone
  streams raw I420 frames. When the phone already negotiates JPEG compression
  the encoder is bypassed and bytes are forwarded as-is.

Pillow is required: without it frames are dropped (the caller skips ``None``).
"""

from __future__ import annotations

import io
from threading import Lock

_LOCK = Lock()
_HAS_PIL = False
try:  # noqa: SIM105
    from PIL import Image  # type: ignore

    _HAS_PIL = True
except Exception:  # pragma: no cover
    _HAS_PIL = False


def has_pillow() -> bool:
    return _HAS_PIL


def i420_to_image(
    payload: bytes,
    width: int,
    height: int,
    size: tuple[int, int] | None = None,
) -> "Image.Image | None":
    """Convert one planar I420 frame (Y plane, then U, then V, chroma
    subsampled 2×2) to an RGB Pillow image.

    Pillow has no raw decoder for planar 4:2:0 data (``"YCbCr"`` expects
    interleaved 3-byte pixels), so the three planes are wrapped separately,
    brought to a common size and merged. When *size* is given the planes are
    resized straight to it, which is much cheaper than converting the full
    frame first and downscaling afterwards.

    Returns None when Pillow is missing or *payload* is shorter than one frame.
    """
    if not _HAS_PIL or width <= 0 or height <= 0:
        return None
    y_size = width * height
    cw, ch = (width + 1) // 2, (height + 1) // 2
    c_size = cw * ch
    if len(payload) < y_size + 2 * c_size:
        return None
    target = size or (width, height)
    y = Image.frombytes("L", (width, height), payload[:y_size])
    u = Image.frombytes("L", (cw, ch), payload[y_size:y_size + c_size])
    v = Image.frombytes("L", (cw, ch), payload[y_size + c_size:y_size + 2 * c_size])
    planes = []
    for plane in (y, u, v):
        if plane.size != target:
            plane = plane.resize(target, Image.BILINEAR)
        planes.append(plane)
    return Image.merge("YCbCr", planes).convert("RGB")


def encode_i420_as_jpeg(
    payload: bytes,
    width: int,
    height: int,
    quality: int = 75,
) -> bytes | None:
    """Public entry point used by the proxy. Returns JPEG bytes or None on
    failure (the caller drops the frame silently so the stream keeps going)."""
    if not payload:
        return None
    img = i420_to_image(payload, width, height)
    if img is None:
        return None
    q = max(1, min(100, int(quality)))
    buf = io.BytesIO()
    with _LOCK:
        try:
            img.save(buf, format="JPEG", quality=q)
        except Exception:  # noqa: BLE001
            return None
    return buf.getvalue()
