#!/usr/bin/env python3
"""Embed the regional page sources and artwork in the standalone installer."""

import argparse
import base64
import io
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
TEXT_FILES = ("template.html", "style.css", "navigation.js", "directory.json", "locales.json", "render.py")
REGIONS = ("US", "JP", "HK", "DE", "TW", "SG")
START = b"    base64 --decode > \"$work/pages.zip\" <<'XUI_REGIONAL_PAGE_BUNDLE'\n"
END = b"XUI_REGIONAL_PAGE_BUNDLE\n"


def make_bundle(pages):
    data = io.BytesIO()
    with ZipFile(data, "w") as archive:
        names = list(TEXT_FILES) + [f"art/{region}.webp" for region in REGIONS]
        for name in names:
            path = pages / name
            # Git checkouts may use CRLF on Windows. Bundle text with Linux line endings.
            if name in TEXT_FILES:
                content = path.read_text(encoding="utf-8").encode("utf-8")
            else:
                content = path.read_bytes()
            info = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, content, compress_type=ZIP_DEFLATED, compresslevel=9)
    encoded = base64.b64encode(data.getvalue())
    return b"\n".join(encoded[offset:offset + 76] for offset in range(0, len(encoded), 76))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if the embedded bundle is out of date")
    args = parser.parse_args()
    installer = ROOT / "install-xui-dual443.sh"
    original = installer.read_bytes()
    if original.count(START) != 1 or original.count(END) != 1:
        parser.exit(1, "Missing or duplicate page bundle markers in the installer\n")
    start = original.index(START) + len(START)
    end = original.index(END, start)
    updated = original[:start] + make_bundle(ROOT / "pages") + b"\n" + original[end:]
    if original == updated:
        print("Regional page bundle is up to date.")
    elif args.check:
        parser.exit(1, "Regional page bundle is stale. Run python3 scripts/bundle-pages.py\n")
    else:
        installer.write_bytes(updated)
        print("Updated the regional page bundle.")


if __name__ == "__main__":
    main()
