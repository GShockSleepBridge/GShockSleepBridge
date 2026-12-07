import plistlib
import sys
from pathlib import Path

app = Path(sys.argv[1])
with (app / "Info.plist").open("rb") as file:
    info = plistlib.load(file)
with Path("App/HealthKit.entitlements").open("rb") as file:
    entitlements = plistlib.load(file)
assert entitlements.get("com.apple.developer.healthkit") is True, "Source has no HealthKit capability"
assert "bluetooth-central" in info.get("UIBackgroundModes", []), "Missing background BLE mode"
for key in ("NSBluetoothAlwaysUsageDescription", "NSHealthUpdateUsageDescription"):
    assert info.get(key), f"Missing {key}"
print("Compiled Info.plist and source entitlements verified")
