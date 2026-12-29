"""Run on a fresh macOS runner. Uses only Apple's CLI tools and Python 3."""
from contextlib import nullcontext
import json
import os
import platform
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "ci-output"
SHOTS = ("01-start", "02-watered", "03-grown")
PNG = b"\x89PNG\r\n\x1a\n"
PROJECT = ["xcodebuild", "-project", os.environ.get("SPROUT_PROJECT", "Sprout.xcodeproj"),
           "-scheme", "Sprout"]


def execute(args, log, timeout=90):
    """Keep full compiler output, propagate failures and bound each stage."""
    command = [str(a) for a in args]
    print("+", " ".join(command))
    target = OUT / log
    # Keep warnings separate from machine-readable xcresulttool output.
    diagnostics = ((OUT / (target.stem + "-stderr.log")).open("wb") if log.endswith(".json")
                   else nullcontext(subprocess.STDOUT))
    with target.open("wb") as stream, diagnostics as err:
        code = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=err,
                              timeout=timeout).returncode
    text = target.read_text(encoding="utf-8", errors="replace")
    if code:
        print("\n".join(text.splitlines()[-45:]))
        raise RuntimeError(f"{command[0]} exited {code} ({log})")
    return text


def select_iphone(inventory):
    """Use CoreSimulator's inventory, even if Xcode only lists a placeholder."""
    runtimes = [r for r in inventory["runtimes"] if r.get("isAvailable")
                and ".SimRuntime.iOS-" in r["identifier"]]
    runtimes.sort(key=lambda r: tuple(map(int, r["version"].split("."))), reverse=True)
    for runtime in runtimes:
        devices = inventory["devices"].get(runtime["identifier"], [])
        phones = [d for d in devices if d.get("isAvailable") and d["name"].startswith("iPhone ")]
        if phones:
            device = max(phones, key=lambda d: (d["name"] == "iPhone 17 Pro", d["name"]))
            return device["udid"], f"{device['name']} / iOS {runtime['version']}"
    if not runtimes:
        return None
    runtime = runtimes[0]
    types = runtime.get("supportedDeviceTypes") or inventory.get("devicetypes", [])
    phones = [d for d in types if d["name"].startswith("iPhone ")]
    if not phones:
        return None
    model = max(phones, key=lambda d: (d["name"] == "iPhone 17 Pro", d["name"]))
    udid = execute(["xcrun", "simctl", "create", "Sprout CI", model["identifier"],
                    runtime["identifier"]], "create.log").strip().splitlines()[-1]
    return udid, f"{model['name']} / iOS {runtime['version']}"


def simulator():
    # On a cold VM the runtime images may still be mounting on the first call.
    for delay in (0, 5, 15):
        time.sleep(delay)
        inventory = json.loads(execute(["xcrun", "simctl", "list", "-j"], "simulators.json"))
        phone = select_iphone(inventory)
        if phone:
            return phone
    raise RuntimeError("No available iPhone runtime. See simulators.json and xcode.log.")


def extract_pngs(raw):
    """xcresulttool uses UUID filenames. Match the attachment's display name."""
    manifest = raw / "manifest.json"
    shutil.copyfile(manifest, OUT / "attachments.json")
    groups = json.loads(manifest.read_text(encoding="utf-8"))
    if isinstance(groups, dict):
        groups = [groups] if "attachments" in groups else groups.get("tests", [])
    dest = OUT / "screenshots"
    dest.mkdir(exist_ok=True)
    found = set()
    for group in groups:
        for item in group.get("attachments", []):
            filename = item.get("exportedFileName", "")
            if not filename or Path(filename).name != filename:
                continue
            source = raw / filename
            if not source.is_file() or source.is_symlink():
                continue
            names = [item.get(k) or "" for k in ("suggestedHumanReadableName", "name", "exportedFileName")]
            label = next((key for key in SHOTS if any(key in n for n in names)), None)
            if not label or label in found:
                continue
            target = dest / (label + ".png")
            if source.read_bytes().startswith(PNG):
                shutil.copyfile(source, target)
            else:
                execute(["sips", "-s", "format", "png", source, "--out", target], label + ".log")
            data = target.read_bytes()
            if not data.startswith(PNG) or len(data) < 32 or data[12:16] != b"IHDR":
                raise RuntimeError(f"Invalid screenshot {label}")
            found.add(label)
    missing = sorted(set(SHOTS) - found)
    if missing:
        raise RuntimeError("Missing UI screenshots: " + ", ".join(missing))


def summarize(problems, device):
    errors = []
    for name in ("build.log", "test.log", "boot.log", "export.log"):
        path = OUT / name
        if not path.exists():
            continue
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if re.search(r"\berror:|\bfatal error\b|Test Case .*failed|Testing failed:|"
                         r"Failed to (?:build|install|launch)|\*\* .* FAILED \*\*", line, re.I):
                project_dir = str(Path(PROJECT[2]).resolve().parent)
                errors.append(line.replace(project_dir + "/", "").replace(str(ROOT) + "/", "").strip()[:1000])
    lines = list(dict.fromkeys(errors))[:60] + problems
    if not problems:
        lines = ["Build, unit tests, UI tests and all three screenshots passed."]
    report = "\n".join(lines) + "\n"
    (OUT / "errors.txt").write_text(report, encoding="utf-8")
    print(report)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        status = "Failed" if problems else "Passed"
        with open(summary, "a", encoding="utf-8") as file:
            file.write(f"### Sprout · {status}\n\n{device}\n\n")
            file.write("~~~text\n" + report[:6000].replace("~~~", "---") + "\n~~~\n")
            file.write("\nDownload the run artifact for logs and available screenshots.\n")


def run(temp):
    problems = []
    device = "Simulator not selected"
    result = temp / "Tests.xcresult"
    try:
        print(execute(["xcodebuild", "-version"], "xcode.log"))
        udid, device = simulator()
        print(device, udid)
        (OUT / "device.txt").write_text(device + "\n" + udid + "\n", encoding="utf-8")
        base = PROJECT + ["-configuration", "Debug", "-sdk", "iphonesimulator",
                          "-derivedDataPath", temp / "DerivedData", "-parallel-testing-enabled", "NO"]
        # Build before boot to keep the simulator and the Swift compiler from
        # contending for RAM on a standard runner. No destination scan is required.
        execute(base + ["-destination", "generic/platform=iOS Simulator", "-jobs", "2",
                        "ARCHS=" + platform.machine(), "build-for-testing"], "build.log", 420)
        print("Build succeeded. Booting", device)
        execute(["xcrun", "simctl", "bootstatus", udid, "-b"], "boot.log", 210)
        execute(base + ["-destination", "platform=iOS Simulator,id=" + udid,
                        "-destination-timeout", "120", "-resultBundlePath", result,
                        "test-without-building"], "test.log", 330)
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as exc:
        problems.append(str(exc))

    if result.is_dir():
        try:
            summary = execute(["xcrun", "xcresulttool", "get", "test-results", "summary",
                               "--path", result], "tests.json")
            stats = json.loads(summary)
            print("Passed:", stats.get("passedTests"), "Failed:", stats.get("failedTests"))
            if stats.get("failedTests", 0) or stats.get("passedTests", 0) < 4:
                problems.append("Expected at least four passing tests. See tests.json.")
        except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as exc:
            problems.append(f"Cannot read test summary: {exc}")
        try:
            raw = temp / "attachments"
            execute(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                     "--output-path", raw], "export.log", 90)
            extract_pngs(raw)
        except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as exc:
            problems.append(f"Screenshot export: {exc}")
    elif not problems:
        problems.append("No .xcresult was produced.")
    summarize(problems, device)
    return int(bool(problems))


if __name__ == "__main__":
    # A fresh checkout prevents stale screenshots from passing a later run.
    OUT.mkdir(exist_ok=bool(os.environ.get("SPROUT_PROJECT")))
    with tempfile.TemporaryDirectory(prefix="sprout-") as directory:
        sys.exit(run(Path(directory)))
