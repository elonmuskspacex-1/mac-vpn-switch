#!/usr/bin/env python3
"""Write CFBundleShortVersionString and CFBundleVersion from AppVersion.swift."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parents[1]
source = (root / "Sources/HuanxianCore/AppVersion.swift").read_text(encoding="utf-8")
short = re.search(r'static let short = "([^"]+)"', source)
build = re.search(r'static let build = "([^"]+)"', source)
if short is None or build is None:
    sys.exit("AppVersion.swift 里没有 short 或 build")
if len(sys.argv) != 2:
    sys.exit("用法: stamp-version.py Info.plist")
plist = pathlib.Path(sys.argv[1])
text = plist.read_text(encoding="utf-8")
text, short_count = re.subn(
    r"(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*",
    r"\g<1>" + short.group(1),
    text,
    count=1,
)
text, build_count = re.subn(
    r"(<key>CFBundleVersion</key>\s*<string>)[^<]*",
    r"\g<1>" + build.group(1),
    text,
    count=1,
)
if short_count != 1 or build_count != 1:
    sys.exit("Info.plist 缺少版本字段")
plist.write_text(text, encoding="utf-8")
