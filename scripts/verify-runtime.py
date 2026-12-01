"""Hardware integration test. Temporarily changes menu-bar settings, then restores."""
import pathlib
import signal
import subprocess
import time

root = pathlib.Path(__file__).resolve().parents[1]
exe = root / "build/Rim.app/Contents/MacOS/Rim"
journal = pathlib.Path.home() / "Library/Application Support/ScreenBar/baseline.json"

def diagnostic():
    return subprocess.check_output([str(exe), "--diagnose"], text=True)

def state(text):
    return [line for line in text.splitlines() if line.startswith(("Native autohide:", "Stored preferences:", "Recovery journal:")) or "forceVisible=" in line]

if journal.exists():
    raise SystemExit("An active or pending recovery journal exists. Quit Rim and restore before testing.")

before = diagnostic()
print("BASELINE\n" + before, flush=True)
print("Testing normal app exit with the settings window...", flush=True)
subprocess.run([str(exe), "--settings", "--run-for", "2"], check=True, timeout=15)
time.sleep(0.5)
assert state(diagnostic()) == state(before), "Normal exit did not restore the baseline"
print("PASS normal exit restores baseline", flush=True)

print("Testing SIGKILL recovery during a real display override...", flush=True)
probe = subprocess.Popen([str(exe), "--probe"], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
try:
    for line in probe.stdout:
        print(line, end="", flush=True)
        if "forceVisible=true" in line:
            probe.send_signal(signal.SIGKILL)
            probe.wait(timeout=5)
            break
    else:
        raise AssertionError("Probe did not reach forced visibility")
    deadline = time.monotonic() + 8
    while journal.exists() and time.monotonic() < deadline:
        time.sleep(0.1)
    after = diagnostic()
    print("AFTER WATCHDOG\n" + after, flush=True)
    assert not journal.exists(), "Watchdog left a recovery journal"
    assert state(after) == state(before), "Watchdog did not restore the exact baseline"
    print("PASS SIGKILL watchdog restores baseline", flush=True)
finally:
    if probe.poll() is None:
        probe.kill()
        probe.wait(timeout=5)
        time.sleep(1)
    if journal.exists():
        subprocess.run([str(exe), "--restore"], check=True, timeout=10)
