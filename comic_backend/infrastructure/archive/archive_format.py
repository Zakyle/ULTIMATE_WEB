"""漫画压缩包格式识别：导入和阅读共用，保证两边认的格式一致。"""

from __future__ import annotations

from pathlib import Path
from typing import Any

# 漫画专用后缀对应的常规格式
_COMIC_SUFFIXES = {".cbz": ".zip", ".cbr": ".rar", ".cb7": ".7z"}
_MAGIC = ((b"PK", ".zip"), (b"Rar!", ".rar"), (b"7z\xbc\xaf\x27\x1c", ".7z"))

ARCHIVE_EXTENSIONS = {".zip", ".rar", ".7z", *_COMIC_SUFFIXES}


def detect_archive_suffix(source: Any, suffix: str) -> str:
    """返回 .zip / .rar / .7z。source 是文件路径或压缩包内容。

    以文件头为准（不少 .cbr 其实是 zip），认不出来再看后缀。
    """
    head = b""
    if isinstance(source, (bytes, bytearray)):
        head = bytes(source[:8])
    else:
        try:
            with open(Path(str(source)), "rb") as file:
                head = file.read(8)
        except OSError:
            pass
    for magic, detected in _MAGIC:
        if head.startswith(magic):
            return detected
    suffix = str(suffix or "").lower()
    return _COMIC_SUFFIXES.get(suffix, suffix)
