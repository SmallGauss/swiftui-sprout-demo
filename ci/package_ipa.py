"""Adapted from hoangnd107/ios-swiftui-app-template's MIT-licensed ios-build.yml."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from run import OUT, PROJECT, ROOT, execute

IPA = "Sprout-unsigned.ipa"


def verify(path):
    """Validate the finished zip, including the Mach-O platform (arm64 alone is ambiguous)."""
    with ZipFile(path) as z:
        prefix = "Payload/Sprout.app/"
        if z.testzip() or not all(n == "Payload/" or n.startswith(prefix) for n in z.namelist()):
            raise ValueError("Invalid IPA layout or CRC")
        info = plistlib.loads(z.read(prefix + "Info.plist"))
        if (info.get("CFBundlePackageType") != "APPL" or info.get("CFBundleIdentifier") != "org.example.sprout"
                or info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]
                or info.get("DTPlatformName") != "iphoneos" or info.get("CFBundleExecutable") != "Sprout"):
            raise ValueError("Unexpected app identity or platform")
        if any("_CodeSignature/" in n or n.endswith(".mobileprovision") for n in z.namelist()):
            raise ValueError("Unexpected signing or provisioning material")
        exe = z.getinfo(prefix + "Sprout")
        if not (exe.external_attr >> 16) & 0o111:
            raise ValueError("Executable bit missing")
        data = z.read(exe)
        magic, cpu, _, kind, count, size = struct.unpack_from("<6I", data)
        if (magic, cpu, kind) != (0xFEEDFACF, 0x0100000C, 2) or size + 32 > len(data):
            raise ValueError("Expected an arm64 Mach-O executable")
        offset = 32
        platforms = []
        for _ in range(count):
            command, length = struct.unpack_from("<II", data, offset)
            if length < 8 or offset + length > size + 32:
                raise ValueError("Invalid Mach-O load command")
            if command == 0x32:  # LC_BUILD_VERSION. iOS = 2, iOS Simulator = 7.
                platforms.append(struct.unpack_from("<I", data, offset + 8)[0])
            offset += length
        if platforms != [2]:
            raise ValueError(f"Not a device binary. Platform values: {platforms}")
        return dict(bundle_id=info["CFBundleIdentifier"], version=info["CFBundleShortVersionString"],
                    minimum_ios=info["MinimumOSVersion"], sdk=info["DTSDKName"],
                    architecture="arm64", platform="iPhoneOS", provisioned=False,
                    sha256=hashlib.sha256(path.read_bytes()).hexdigest())


def package(temp):
    dd = temp / "DeviceBuild"
    execute(PROJECT + ["-configuration", "Release", "-sdk", "iphoneos",
                       "-destination", "generic/platform=iOS", "-derivedDataPath", dd,
                       "-jobs", "2", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=NO", "CODE_SIGNING_ALLOWED=NO",
                       "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY=", "build"], "device-build.log", 300)
    app = dd / "Build/Products/Release-iphoneos/Sprout.app"
    payload = temp / "Payload"
    payload.mkdir()
    shutil.copytree(app, payload / app.name, symlinks=True)
    subprocess.run(["/usr/bin/zip", "-qry", IPA, "Payload"], cwd=temp, check=True, timeout=30)
    result = verify(temp / IPA)
    result["commit"] = os.environ.get("GITHUB_SHA", "")
    (OUT / "ipa.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    (OUT / (IPA + ".sha256")).write_text(f"{result['sha256']}  {IPA}\n", encoding="ascii")
    shutil.copyfile(temp / IPA, OUT / IPA)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    if len(sys.argv) == 2:
        print(json.dumps(verify(Path(sys.argv[1])), indent=2))
        sys.exit(0)
    report = OUT / "errors.txt"
    try:
        with tempfile.TemporaryDirectory(prefix="sprout-device-") as directory:
            package(Path(directory))
        message = "Verified unsigned iPhone IPA (arm64). Local signing is required to install."
        with report.open("a", encoding="utf-8") as file:
            file.write(message + "\n")
    except Exception as exc:
        message = f"Device IPA failed: {exc}"
        log = OUT / "device-build.log"
        details = []
        if log.exists():
            details = [line.replace(str(Path(PROJECT[2]).resolve().parent) + "/", "")
                       for line in log.read_text(encoding="utf-8", errors="replace").splitlines()
                       if "error:" in line.lower()][:30]
        report.write_text("\n".join(details + [message]) + "\n", encoding="utf-8")
        print(message, file=sys.stderr)
        sys.exit(1)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as file:
            file.write("\n### Device build\n\n" + message + "\n")
