"""Run the standalone consumer, then remove only our temporary installation."""
import argparse
from pathlib import Path
import subprocess
import time

PACKAGE = "dev.airpulse.nativecheck"
APK = Path(__file__).parent / "consumer/build/outputs/apk/release/fitbit-air-native-consumer-release.apk"

parser = argparse.ArgumentParser()
target = parser.add_mutually_exclusive_group(required=True)
target.add_argument("--phone", metavar="SERIAL")
target.add_argument("--emulator", action="store_true")
parser.add_argument("--tap", action="store_true")
args = parser.parse_args()
if args.tap and not args.phone:
    parser.error("--tap requires --phone")
mode = "tap" if args.tap else "phone" if args.phone else "emulator"
serial = args.phone or subprocess.check_output(["adb", "-e", "get-serialno"], text=True).strip()


def adb(*command, check=True):
    return subprocess.run(["adb", "-s", serial, *command], text=True, stdout=subprocess.PIPE,
                          check=check, timeout=60).stdout.strip()


if adb("shell", "pm", "list", "packages", PACKAGE):
    raise SystemExit("Check app already installed, refusing to replace it")
if "Success" not in adb("install", "--no-streaming", str(APK)):
    raise SystemExit("Install failed")
try:
    if args.phone and int(adb("shell", "getprop", "ro.build.version.sdk")) >= 31:
        adb("shell", "pm", "grant", PACKAGE, "android.permission.BLUETOOTH_CONNECT")
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/.MainActivity", "--es", "mode", mode)
    pid = adb("shell", "pidof", PACKAGE)
    deadline = time.monotonic() + 100
    while time.monotonic() < deadline:
        lines = adb("logcat", "-d", "--pid=" + pid, "-v", "raw", "-s", "NativeAirCheck:I").splitlines()
        if any(line.startswith(("PASS", "FAIL")) for line in lines):
            print(*lines, sep="\n")
            if lines[-1] != "PASS " + mode:
                raise SystemExit("Check failed or wrong build variant")
            break
        if adb("shell", "pidof", PACKAGE, check=False) != pid:
            raise SystemExit("Check app exited early")
        time.sleep(1)
    else:
        raise SystemExit(f"Timed out: {lines}")
finally:
    adb("uninstall", PACKAGE)
