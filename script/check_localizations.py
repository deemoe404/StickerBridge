"""Check the actual shipping Swift compiler output, including helper errors."""
import json
import re
import subprocess
import sys
from pathlib import Path


def table(path):
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", path]))


keys = set()
for folder in sys.argv[1:]:
    for path in Path(folder).glob("*.stringsdata"):
        entries = json.loads(path.read_text())["tables"].get("Localizable", [])
        keys.update(item["key"] for item in entries)
# Proper names and punctuation-only numeric labels need no translation.
keys -= {"QQ", "iMessage", "+%@", "%@ / %@", "%lld / %lld"}
if len(keys) < 400:
    sys.exit("Missing compiler localization data")
defaults = table("Resources/Info.plist")
if defaults.get("CFBundleDevelopmentRegion") != "en" or any(
        defaults.get(key) != "Stickie" for key in ("CFBundleDisplayName", "CFBundleName", "CFBundleExecutable")):
    sys.exit("Stickie.app requires matching base names and an English fallback")
reference = table("Resources/en.lproj/Localizable.strings")
for lang, name in (("zh-Hans", "贴贴"), ("zh-Hant", "貼貼"), ("en", "Stickie")):
    root = Path("Resources") / (lang + ".lproj")
    strings = table(root / "Localizable.strings")
    if strings.keys() != reference.keys():
        sys.exit(f"{lang}: inconsistent translation keys: {sorted(strings.keys() ^ reference.keys())}")
    missing = keys - strings.keys()
    if missing:
        sys.exit(f"{lang}: missing translations: {sorted(missing)}")
    for key, value in strings.items():
        if not value or re.findall(r"%(@|lld|.)", key) != re.findall(r"%(@|lld|.)", value):
            sys.exit(f"{lang}: bad placeholders for {key}")
    info = table(root / "InfoPlist.strings")
    if any(info.get(key) != name for key in ("CFBundleDisplayName", "CFBundleName")) or strings.get("贴贴") != name:
        sys.exit(f"{lang}: inconsistent app name")
    if not info.get("NSAppDataUsageDescription"):
        sys.exit(f"{lang}: missing privacy description")
print(f"PASS zh-Hans + zh-Hant + en: {len(keys)} localized keys")
