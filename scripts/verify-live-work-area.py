"""Regression test using an AppKit process that stays open during native changes.

Temporarily changes real settings. Requires one active external display and a
stopped Rim app. The probe's journal/watchdog restore the original state.
"""
import pathlib
import re
import subprocess
import time

root = pathlib.Path(__file__).resolve().parents[1]
exe = root / "build/Rim.app/Contents/MacOS/Rim"
initial = subprocess.check_output([str(exe), "--diagnose"], text=True)
displays = [line for line in initial.splitlines() if "builtIn=" in line]
if len(displays) != 1 or "builtIn=false" not in displays[0] or "Recovery journal: true" in initial:
    raise SystemExit("This hardware test requires one active external display and no recovery journal.")
original_inset = re.search(r"topInset=([\d.]+)", displays[0]).group(1)
subprocess.run([
    "xcrun", "swiftc", "-swift-version", "5", "-module-cache-path", "build/ModuleCache",
    "-framework", "AppKit", "Sources/Core.swift", "Sources/SkyLight.swift",
    "Tests/WorkAreaMonitor/main.swift", "-o", "build/WorkAreaMonitor",
], cwd=root, check=True)
log_path = root / "build/work-area-regression.txt"
with log_path.open("w") as log:
    monitor = subprocess.Popen([str(root / "build/WorkAreaMonitor")], stdout=log, stderr=subprocess.STDOUT)
    try:
        deadline = time.monotonic() + 3
        while "top=" not in log_path.read_text():
            if time.monotonic() > deadline:
                raise AssertionError("Monitor did not become ready")
            time.sleep(0.05)
        probe = subprocess.Popen([str(exe), "--probe"], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        lines = []
        checked = False
        for line in probe.stdout:
            print(line, end="", flush=True)
            lines.append(line)
            if line.startswith("AUTOHIDE (temporary)"):
                samples = [sample for sample in log_path.read_text().splitlines() if "top=" in sample]
                assert "top=0.0 hidden=true" in samples[-1], "Existing AppKit process kept stale top inset"
                checked = True
        assert probe.wait(timeout=5) == 0
        assert checked
        output = "".join(lines)
        visible = output.split("FORCE VISIBLE (temporary)")[1].split("AUTOHIDE (temporary)")[0]
        assert "forceVisible=true" in visible, "Native publication cleared the display override"
        monitor.wait(timeout=18)
    finally:
        if "probe" in locals() and probe.poll() is None:
            probe.kill(); probe.wait(timeout=5)
            time.sleep(1)
            subprocess.run([str(exe), "--restore"], check=True, timeout=10)
        if monitor.poll() is None:
            monitor.terminate(); monitor.wait(timeout=5)
samples = [sample for sample in log_path.read_text().splitlines() if "top=" in sample]
assert f"top={original_inset} " in samples[-1], "Live process did not observe restoration"
print("PASS existing AppKit process updates without relaunch; override and baseline preserved")
