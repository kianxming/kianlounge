"""Package only the unsigned device app for personal signing."""

import hashlib
import plistlib
import subprocess
from pathlib import Path, PurePosixPath
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

app = Path("DerivedData/Build/Products/Release-iphoneos/HermesMobile.app")
ipa = Path("OMH.ipa")
root = PurePosixPath("Payload", app.name)
extensions = {"PlugIns", "Extensions"}
live_keys = {"NSSupportsLiveActivities", "NSSupportsLiveActivitiesFrequentUpdates"}

if not app.is_dir():
    raise SystemExit(f"Missing device app: {app}")

with ZipFile(ipa, "w", compression=ZIP_DEFLATED) as archive:
    for file in app.rglob("*"):
        relative = file.relative_to(app)
        if relative.parts[0] in extensions or not file.is_file():
            continue
        if relative == Path("Info.plist"):
            info = plistlib.loads(file.read_bytes())
            for key in live_keys:
                info.pop(key, None)
            entry = ZipInfo.from_file(file, str(root / "Info.plist"))
            archive.writestr(entry, plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
        else:
            archive.write(file, str(root / relative))

with ZipFile(ipa) as archive:
    paths = [PurePosixPath(name) for name in archive.namelist()]
    if not paths or any(path.parts[:2] != root.parts for path in paths):
        raise SystemExit(f"Expected exactly one app at {root}")
    for path in paths:
        if extensions.intersection(path.parts) or any(part.endswith(".appex") for part in path.parts):
            raise SystemExit(f"Unexpected embedded extension: {path}")
    info = plistlib.loads(archive.read(str(root / "Info.plist")))
    if info.get("CFBundleIdentifier") != "com.kianlounge.omh":
        raise SystemExit(f"Wrong bundle ID: {info.get('CFBundleIdentifier')}")
    if live_keys.intersection(info):
        raise SystemExit("Live Activity keys remain in Info.plist")
    if info.get("HermesKeychainAccessGroup") != "":
        raise SystemExit("Expected an empty HermesKeychainAccessGroup in Info.plist")
    binary = app / info["CFBundleExecutable"]
    archive.getinfo(str(root / binary.name))

arch = subprocess.check_output(["xcrun", "lipo", "-archs", binary], text=True).strip()
if arch != "arm64":
    raise SystemExit(f"Expected arm64, got {arch}")
build = subprocess.check_output(["xcrun", "vtool", "-show-build", binary], text=True)
if not any(line.split() == ["platform", "IOS"] for line in build.splitlines()):
    raise SystemExit(f"Expected an iOS device executable, got:\n{build}")

print(f"Version {info['CFBundleShortVersionString']} ({info['CFBundleVersion']}), minimum iOS {info['MinimumOSVersion']}")
print(f"{ipa}: {ipa.stat().st_size} bytes, SHA-256 {hashlib.sha256(ipa.read_bytes()).hexdigest()}")
