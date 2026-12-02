"""Choose a locally usable distribution profile and verify the exported Eidola IPA."""
import datetime as dt
import fnmatch
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import zipfile

TEAM = "CB6V77L93X"
BUNDLE = "io.eidola.app"


def profile(path):
    data = subprocess.check_output(["security", "cms", "-D", "-i", path], stderr=subprocess.DEVNULL)
    return plistlib.loads(data)


def matches(data, required, now):
    ent = data["Entitlements"]
    if (data.get("TeamIdentifier") != [TEAM] or data["ExpirationDate"] <= now
            or data.get("ProvisionedDevices") or data.get("ProvisionsAllDevices")
            or ent.get("application-identifier") != f"{TEAM}.{BUNDLE}"
            or ent.get("get-task-allow") or not ent.get("beta-reports-active")):
        return False
    for key, values in required.items():
        allowed = ent.get(key, [])
        if isinstance(allowed, str):
            allowed = [allowed]
        if any(not any(fnmatch.fnmatchcase(value, pattern) for pattern in allowed) for value in values):
            return False
    return True


def select(options, required):
    identities = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    valid = set(re.findall(r'([0-9A-F]{40}) "Apple Distribution:', identities))
    if not valid:
        raise SystemExit("Mac runner needs an unlocked Apple Distribution signing identity with its private key.")
    choices = []
    for folder in ("Library/Developer/Xcode/UserData/Provisioning Profiles", "Library/MobileDevice/Provisioning Profiles"):
        for path in (Path.home() / folder).glob("*.mobileprovision"):
            data = profile(path)
            if matches(data, required, dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)):
                for cert in data["DeveloperCertificates"]:
                    fingerprint = hashlib.sha1(cert).hexdigest().upper()
                    if fingerprint in valid:
                        choices.append((data["ExpirationDate"], data["UUID"], fingerprint))
    if not choices:
        raise SystemExit("Install an App Store Connect profile for io.eidola.app matching the Mac identity, Sign in with Apple and Associated Domains.")
    _, uuid, cert = max(choices)
    options.write_bytes(plistlib.dumps({"method": "app-store-connect", "teamID": TEAM, "destination": "export",
        "signingStyle": "manual", "signingCertificate": cert, "provisioningProfiles": {BUNDLE: uuid},
        "manageAppVersionAndBuildNumber": False}))
    print(uuid)


def verify(ipa, number, required, directory):
    with zipfile.ZipFile(ipa) as archive:
        if any(name.startswith("/") or ".." in Path(name).parts for name in archive.namelist()):
            raise SystemExit("Invalid IPA paths")
    subprocess.run(["ditto", "-x", "-k", ipa, directory], check=True)
    app, = (directory / "Payload").glob("*.app")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if (info["CFBundleIdentifier"] != BUNDLE or info["CFBundleVersion"] != number
            or info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]):
        raise SystemExit("Unexpected bundle, platform or build number")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    subprocess.run(["lipo", app / info["CFBundleExecutable"], "-verify_arch", "arm64"], check=True)
    signed = plistlib.loads(subprocess.check_output(["codesign", "-d", "--entitlements", ":-", app], stderr=subprocess.DEVNULL))
    if (signed.get("application-identifier") != TEAM + "." + BUNDLE or signed.get("get-task-allow")
            or any(not set(values).issubset(signed.get(key, [])) for key, values in required.items())
            or not matches(profile(app / "embedded.mobileprovision"), required, dt.datetime.now(dt.timezone.utc).replace(tzinfo=None))):
        raise SystemExit("Invalid distribution signature, entitlements or provisioning profile")
    print("Verified Eidola " + info["CFBundleShortVersionString"] + " (" + number + ") for iPhoneOS")


if __name__ == "__main__":
    required = plistlib.loads((Path(__file__).resolve().parents[1] / "Config/Eidola.entitlements").read_bytes())
    if sys.argv[1] == "select":
        select(Path(sys.argv[2]), required)
    elif sys.argv[1] == "verify":
        verify(Path(sys.argv[2]), sys.argv[3], required, Path(sys.argv[4]))
    else:
        raise SystemExit("Expected select or verify")
