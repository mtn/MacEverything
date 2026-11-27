#!/usr/bin/env python3
"""Build the local MacEverything release on an Apple silicon Mac.

Install Xcode and the Homebrew re2 and abseil formulae, then run
python3 scripts/build-local.py from the repository root. The ad-hoc signed
app is written to build/Release/MacEverything.app, with logs in build/logs.
macOS may require a new Full Disk Access grant when installing a rebuilt app.
"""
from pathlib import Path
import hashlib
import json
import shutil
import stat
import subprocess

ROOT = Path(__file__).resolve().parent.parent
BUILD_LOGS = ROOT / "build" / "logs"
APP = ROOT / "build/Release/MacEverything.app"
EXE = APP / "Contents/MacOS/MacEverything"


def run(command, log=None):
    if log:
        with (BUILD_LOGS / log).open("w") as output:
            subprocess.run(command, cwd=ROOT, stdin=subprocess.DEVNULL,
                           stdout=output, stderr=subprocess.STDOUT, check=True)
    else:
        subprocess.run(command, cwd=ROOT, stdin=subprocess.DEVNULL, check=True)


def dependencies(binary):
    output = subprocess.check_output(["otool", "-L", str(binary)], text=True)
    return [line.strip().split(" (compatibility")[0] for line in output.splitlines()[1:]]


BUILD_LOGS.mkdir(parents=True, exist_ok=True)
run(["make", "-j", "2", "test_all", "RE2_CFLAGS=-I/opt/homebrew/opt/re2/include -I/opt/homebrew/opt/abseil/include"], "test-build.log")
run(["./test_all", "--fast"], "fast-tests.log")
run(["xcodebuild", "-project", "MacEverything.xcodeproj", "-scheme", "MacEverything",
     "-configuration", "Release", "-jobs", "2", "build", "SYMROOT=" + str(ROOT / "build"),
     "CODE_SIGN_IDENTITY=-", "CODE_SIGN_STYLE=Manual", "DEVELOPMENT_TEAM=", "GCC_OPTIMIZATION_LEVEL=3"], "gui-build.log")
frameworks = APP / "Contents/Frameworks"
frameworks.mkdir(exist_ok=True)
queue = [EXE]
libraries = {}
while queue:
    for dependency in dependencies(queue.pop()):
        if not dependency.startswith("/opt/homebrew/") or dependency in libraries:
            continue
        source = Path(dependency)
        destination = frameworks / source.name
        if destination.exists():
            destination.chmod(destination.stat().st_mode | stat.S_IWUSR)
        shutil.copy2(source, destination)
        destination.chmod(destination.stat().st_mode | stat.S_IWUSR)
        libraries[dependency] = destination
        queue.append(source)
for binary in [EXE, *libraries.values()]:
    for dependency in dependencies(binary):
        if dependency in libraries:
            run(["install_name_tool", "-change", dependency,
                 "@rpath/" + libraries[dependency].name, str(binary)])
    if binary != EXE:
        run(["install_name_tool", "-id", "@rpath/" + binary.name, str(binary)])
for library in libraries.values():
    run(["codesign", "--force", "--sign", "-", str(library)])
run(["codesign", "--force", "--sign", "-", "--entitlements",
     str(ROOT / "MacEverything/MacEverything.entitlements"), str(APP)])
run(["codesign", "--verify", "--deep", "--strict", str(APP)])
for binary in [EXE, *libraries.values()]:
    if any(dependency.startswith("/opt/homebrew/") for dependency in dependencies(binary)):
        raise RuntimeError("Unbundled dependency: " + str(binary))
checksums = {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
             for directory in ["MacEverything", "tests"]
             for path in sorted((ROOT / directory).rglob("*"))
             if path.is_file() and path.suffix in [".cpp", ".h", ".swift", ".plist"]}
(BUILD_LOGS / "source-checksums.json").write_text(json.dumps(checksums, indent=2) + "\n")
print("Verified local app:", APP)
print("Runtime dylibs bundled:", len(libraries))
