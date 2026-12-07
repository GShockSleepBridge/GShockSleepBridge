"""Check the exact IPA after packaging. Signed verification requires macOS."""
import argparse
import plistlib
import subprocess
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("ipa", type=Path)
parser.add_argument("--signed", action="store_true")
args = parser.parse_args()
capability = "com.apple.developer.healthkit"


def require(condition, message):
    if not condition:
        raise SystemExit(message)


with tempfile.TemporaryDirectory() as work:
    subprocess.run(["ditto", "-x", "-k", str(args.ipa.resolve()), work], check=True)
    apps = list((Path(work) / "Payload").glob("*.app"))
    require(len(apps) == 1, "Expected exactly one app in the IPA")
    app = apps[0]
    with (app / "Info.plist").open("rb") as file:
        info = plistlib.load(file)
    require("bluetooth-central" in info.get("UIBackgroundModes", []), "Missing BLE background mode")
    for key in ("NSBluetoothAlwaysUsageDescription", "NSHealthUpdateUsageDescription"):
        require(bool(info.get(key)), f"Missing {key}")
    require(any(app.rglob("Metadata.appintents")), "Missing App Intents metadata")
    if args.signed:
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
        signature = subprocess.check_output(["codesign", "-d", "--entitlements", ":-", str(app)])
        signed_entitlements = plistlib.loads(signature)
        require(signed_entitlements.get(capability) is True, "Signature lacks HealthKit")
        require(not signed_entitlements.get("get-task-allow"), "Signature allows debugger access")
        profile = subprocess.check_output(
            ["security", "cms", "-D", "-i", str(app / "embedded.mobileprovision")]
        )
        profile_entitlements = plistlib.loads(profile)["Entitlements"]
        require(profile_entitlements.get(capability) is True, "Provisioning profile lacks HealthKit")
        require(info["CFBundleIdentifier"] == "org.appfair.app.GShockSleepBridge",
                "Unexpected App Fair bundle identifier")
        require(signed_entitlements.get("application-identifier") ==
                profile_entitlements.get("application-identifier"),
                "Signature and profile application identifiers differ")
print("IPA checks passed")
