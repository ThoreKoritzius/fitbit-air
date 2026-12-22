"""Validate the staged SDK. Optionally sign and package locally, never upload."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent
BUILD = ROOT / "build"
GROUP = "io.github.thorekoritzius"
NAME = "fitbit-air"
VERSION = "0.5.0"
BASE = f"{NAME}-{VERSION}"
PREFIX = Path(GROUP.replace(".", "/")) / NAME / VERSION
STAGE = BUILD / "repository" / PREFIX
FILES = [STAGE / (BASE + suffix) for suffix in
         (".aar", ".pom", ".module", "-sources.jar", "-javadoc.jar")]


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def validate():
    aar, pom, module, sources, docs = FILES
    root = ET.parse(pom).getroot()
    ns = {"": "http://maven.apache.org/POM/4.0.0"}
    for field, value in dict(groupId=GROUP, artifactId=NAME, version=VERSION, packaging="aar").items():
        require(root.findtext(field, namespaces=ns) == value, f"Incorrect {field}")
    for field in ("name", "url", "description", "licenses/license/name", "licenses/license/url",
                  "developers/developer/name", "scm/url", "scm/connection", "scm/developerConnection"):
        require(root.findtext(field, namespaces=ns), f"Missing {field}")
    deps = {dep.findtext("artifactId", namespaces=ns): dep.findtext("scope", namespaces=ns)
            for dep in root.findall("dependencies/dependency", ns)}
    require(deps.get("kotlinx-coroutines-core") == "compile", "Flow needs coroutines at compile time")
    variants = json.loads(module.read_bytes())["variants"]
    for file in (aar, sources):
        digest = hashlib.sha256(file.read_bytes()).hexdigest()
        entries = [item for v in variants for item in v.get("files", []) if item["url"] == file.name]
        require(entries and all(item["sha256"] == digest for item in entries), f"Stale metadata for {file}")
    with ZipFile(aar) as archive:
        for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
            for lib in ("gg", "xp"):
                require(archive.read(f"jni/{abi}/lib{lib}.so").startswith(b"\x7fELF"), f"Invalid {lib} {abi}")
        require(archive.read("proguard.txt").strip(), "Missing consumer rules")
        for path in ("LICENSE", "LICENSE-APACHE-2.0", "THIRD_PARTY_NOTICES.md",
                     "third_party/golden-gate/NOTICE", "third_party/mbedtls/LICENSE",
                     "third_party/lwip/COPYING"):
            require(archive.read("assets/fitbit-air/" + path) == (ROOT.parent.parent / path).read_bytes(),
                    f"Missing or stale {path}")
    with ZipFile(sources) as archive:
        require(archive.read("dev/airpulse/fitbit_air/FitbitAir.kt"), "Missing SDK sources")
    with ZipFile(docs) as archive:
        require(any(f.endswith("dev.airpulse.fitbit_air/-fitbit-air/index.html") and archive.read(f)
                    for f in archive.namelist()), "Missing FitbitAir API documentation")
    print(f"Validated {GROUP}:{NAME}:{VERSION}")


def bundle(key):
    require(re.fullmatch(r"[a-fA-F0-9]{40}", key), "Specify a full OpenPGP v4 fingerprint")
    target = BUILD / f"{BASE}-central.zip"
    with tempfile.TemporaryDirectory(dir=BUILD) as tmp:
        output = Path(tmp) / target.name
        with ZipFile(output, "w") as archive:
            for file in FILES:
                signature = Path(tmp) / (file.name + ".asc")
                subprocess.run(["gpg", "--armor", "--local-user", key, "--output", signature,
                                "--detach-sign", file], check=True)
                subprocess.run(["gpg", "--verify", signature, file], check=True)
                archive.write(signature, PREFIX / signature.name)
                archive.write(file, PREFIX / file.name)
                for algorithm in ("md5", "sha1", "sha256", "sha512"):
                    digest = hashlib.new(algorithm, file.read_bytes(), usedforsecurity=False)
                    archive.writestr(f"{PREFIX}/{file.name}.{algorithm}", digest.hexdigest())
        output.replace(target)
    print(target)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sign", metavar="FINGERPRINT")
    args = parser.parse_args()
    validate()
    if args.sign:
        bundle(args.sign)
