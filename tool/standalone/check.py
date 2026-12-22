"""Build an isolated Flutter consumer, optionally run it on one Android target."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = "dev.airpulse.fitbit_air_smoke"


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def build(work, source, phone, tap):
    cache = work / "pub-cache"
    env = dict(os.environ, PUB_CACHE=str(cache), PUB_HOSTED_URL="https://pub.dev")
    app = work / "fitbit_air_smoke"
    subprocess.run(
        [
            "flutter",
            "create",
            "--no-pub",
            "--platforms=android",
            "--org=dev.airpulse",
            str(app),
        ],
        env=env,
        check=True,
    )
    spec = app / "pubspec.yaml"
    if source == "checkout":
        expected = ROOT
        dependency = "{path: " + json.dumps(str(ROOT)) + "}"
    else:
        with urllib.request.urlopen(
            "https://pub.dev/api/packages/fitbit_air", timeout=30
        ) as r:
            package = json.load(r)
        version = package["latest"]["version"] if source == "latest" else source
        versions = {v["version"]: v for v in package["versions"]}
        require(version in versions, f"Unknown published version {version}")
        expected = cache / "hosted" / "pub.dev" / f"fitbit_air-{version}"
        dependency = json.dumps(version)

    text = spec.read_text()
    require("\ndependencies:\n" in text, "Unexpected Flutter template")
    spec.write_text(
        text.replace(
            "\ndependencies:\n", f"\ndependencies:\n  fitbit_air: {dependency}\n", 1
        )
    )
    shutil.copyfile(Path(__file__).with_name("main.dart"), app / "lib/main.dart")

    def flutter(*args):
        subprocess.run(["flutter", *args], env=env, cwd=app, check=True)

    flutter("pub", "get")
    config = json.loads((app / ".dart_tool/package_config.json").read_text())
    uri = next(p["rootUri"] for p in config["packages"] if p["name"] == "fitbit_air")
    require(
        uri.rstrip("/") == expected.resolve().as_uri(), f"Unexpected SDK source {uri}"
    )
    if source != "checkout":
        digest = cache / "hosted-hashes" / "pub.dev" / f"fitbit_air-{version}.sha256"
        require(
            digest.read_text().strip() == versions[version]["archive_sha256"],
            "Downloaded package digest differs from pub.dev",
        )
    print(f"Testing {uri}", flush=True)
    flutter("analyze", "--no-pub", "lib")
    flutter(
        "build",
        "apk",
        "--release",
        "--no-pub",
        f"--dart-define=AIR_DEVICE_TESTS={str(phone).lower()}",
        f"--dart-define=AIR_HAPTIC_TESTS={str(tap).lower()}",
    )
    apk = app / "build/app/outputs/flutter-apk/app-release.apk"
    with zipfile.ZipFile(apk) as archive:
        for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
            for lib in ("libgg.so", "libxp.so"):
                path = f"lib/{abi}/{lib}"
                require(archive.getinfo(path).file_size > 0, f"Empty {path}")
        for license_file in (
            "LICENSE-APACHE-2.0",
            "third_party/golden-gate/NOTICE",
            "third_party/mbedtls/LICENSE",
            "third_party/lwip/COPYING",
        ):
            archive.getinfo(f"assets/flutter_assets/packages/fitbit_air/{license_file}")
    return apk


def run(apk, serial, phone):
    def adb(*args):
        return subprocess.check_output(
            ["adb", "-s", serial, *args], text=True, timeout=60
        ).strip()

    if not phone:
        require(
            adb("shell", "getprop", "ro.kernel.qemu") == "1",
            "Expected an Android emulator",
        )
    require(
        f"package:{PACKAGE}"
        not in adb("shell", "pm", "list", "packages", PACKAGE).splitlines(),
        "Test app already installed, refusing to replace it",
    )
    installed = adb("install", "--no-streaming", str(apk))
    require("Success" in installed, installed)
    try:
        if phone and int(adb("shell", "getprop", "ro.build.version.sdk")) >= 31:
            adb("shell", "pm", "grant", PACKAGE, "android.permission.BLUETOOTH_CONNECT")
        adb("shell", "am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity")
        pid = adb("shell", "pidof", PACKAGE)
        require(pid.isdigit(), "App did not start")
        deadline = time.monotonic() + (150 if phone else 30)
        seen = 0
        while time.monotonic() < deadline:
            logs = adb("logcat", "-d", "--pid=" + pid, "-v", "raw", "-s", "flutter:I")
            lines = [
                line for line in logs.splitlines() if line.startswith("AirSdkCheck ")
            ]
            for line in lines[seen:]:
                print(line, flush=True)
                require(not line.startswith("AirSdkCheck FAIL"), "SDK check failed")
                if line == "AirSdkCheck PASS":
                    return
            seen = len(lines)
            require(
                adb("shell", "pidof", PACKAGE) == pid, "App exited during the check"
            )
            time.sleep(1)
        raise SystemExit("Timed out waiting for the SDK check")
    finally:
        require("Success" in adb("uninstall", PACKAGE), "Could not remove test app")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source", default="checkout", help="checkout, latest or exact pub.dev version"
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--build", type=Path, metavar="APK", help="save a hardware-free CI app"
    )
    mode.add_argument(
        "--emulator", type=Path, metavar="APK", help="run a previously built CI app"
    )
    mode.add_argument(
        "--phone",
        metavar="SERIAL",
        help="build and test on this unlocked, paired phone",
    )
    parser.add_argument(
        "--tap", action="store_true", help="also send one vibration on the phone"
    )
    args = parser.parse_args()
    if args.tap and not args.phone:
        parser.error("--tap requires --phone")
    if args.emulator:
        serial = subprocess.check_output(
            ["adb", "-e", "get-serialno"], text=True
        ).strip()
        run(args.emulator, serial, False)
        return
    with tempfile.TemporaryDirectory() as directory:
        apk = build(Path(directory).resolve(), args.source, bool(args.phone), args.tap)
        if args.build:
            shutil.copyfile(apk, args.build)
        else:
            run(apk, args.phone, True)


if __name__ == "__main__":
    main()
