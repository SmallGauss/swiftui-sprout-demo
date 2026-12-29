"""Run on a fresh macOS runner. Uses only Apple's CLI tools and Python 3."""
from contextlib import nullcontext
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "ci-output"
SHOTS = ("01-start", "02-watered", "03-grown")
PNG = b"\x89PNG\r\n\x1a\n"
PROJECT = ["xcodebuild", "-project", "Sprout.xcodeproj", "-scheme", "Sprout"]


def execute(args, log, timeout=90):
    """Keep full compiler output, propagate failures and bound each stage."""
    command = [str(a) for a in args]
    print("+", " ".join(command))
    target = OUT / log
    # Keep warnings separate from machine-readable xcresulttool output.
    diagnostics = ((OUT / "summary-stderr.log").open("wb") if log == "tests.json"
                   else nullcontext(subprocess.STDOUT))
    with target.open("wb") as stream, diagnostics as err:
        code = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=err,
                              timeout=timeout).returncode
    text = target.read_text(encoding="utf-8", errors="replace")
    if code:
        print("\n".join(text.splitlines()[-45:]))
        raise RuntimeError(f"{command[0]} exited {code} ({log})")
    return text


def choose_destination(text):
    """Use Xcode's *eligible* destinations, excluding placeholders and devices."""
    choices = []
    for line in text.split("Ineligible destinations", 1)[0].splitlines():
        fields = {}
        for pair in line.strip().strip("{}").split(","):
            key, _, value = pair.partition(":")
            fields[key.strip()] = value.strip()
        name = fields.get("name", "")
        udid = fields.get("id", "")
        if (fields.get("platform") != "iOS Simulator" or not name.startswith("iPhone ")
                or not re.fullmatch(r"[a-fA-F0-9-]{36}", udid) or "error" in fields):
            continue
        version = tuple(int(n) for n in re.findall(r"\d+", fields.get("OS", "")))
        choices.append((version, name == "iPhone 17 Pro", name, udid))
    if not choices:
        raise RuntimeError("No eligible iPhone simulator. Inspect destinations.log and Xcode version.")
    version, _, name, udid = max(choices)
    return udid, f"{name} / iOS {'.'.join(map(str, version))}"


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
    for name in ("build.log", "test.log", "destinations.log", "boot.log", "export.log"):
        path = OUT / name
        if not path.exists():
            continue
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if re.search(r"\berror:|\bfatal error\b|Test Case .*failed|Testing failed:|"
                         r"Failed to (?:build|install|launch)|\*\* .* FAILED \*\*", line, re.I):
                errors.append(line.replace(str(ROOT) + "/", "").strip()[:1000])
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
        destinations = execute(PROJECT + ["-showdestinations"], "destinations.log")
        udid, device = choose_destination(destinations)
        print(device, udid)
        (OUT / "device.txt").write_text(device + "\n" + udid + "\n", encoding="utf-8")
        base = PROJECT + ["-configuration", "Debug", "-destination", "platform=iOS Simulator,id=" + udid,
                          "-derivedDataPath", temp / "DerivedData", "-parallel-testing-enabled", "NO"]
        execute(base + ["build-for-testing"], "build.log", 360)
        print("Build succeeded. Booting simulator.")
        execute(["xcrun", "simctl", "bootstatus", udid, "-b"], "boot.log", 210)
        execute(base + ["-resultBundlePath", result, "test-without-building"], "test.log", 300)
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
        problems.append(str(exc))

    if result.is_dir():
        try:
            summary = execute(["xcrun", "xcresulttool", "get", "test-results", "summary",
                               "--path", result], "tests.json")
            stats = json.loads(summary)
            print("Passed:", stats.get("passedTests"), "Failed:", stats.get("failedTests"))
            if stats.get("failedTests", 0) or stats.get("passedTests", 0) < 3:
                problems.append("Expected at least three passing tests. See tests.json.")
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
    OUT.mkdir(exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="sprout-") as directory:
        sys.exit(run(Path(directory)))
