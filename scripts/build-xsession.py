#!/usr/bin/env python3
"""Build Xsession with the release key stored outside the source checkout."""

import argparse
import os
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("signing_properties", type=Path)
    parser.add_argument(
        "--optimized", action="store_true", help="Enable the R8 release optimization pass."
    )
    args = parser.parse_args()
    properties_file = args.signing_properties.expanduser().resolve()

    properties = {}
    for line in properties_file.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped and not stripped.startswith("#") and "=" in stripped:
            name, value = stripped.split("=", 1)
            properties[name.strip()] = value.strip()

    required = (
        "SESSION_STORE_FILE",
        "SESSION_STORE_PASSWORD",
        "SESSION_KEY_ALIAS",
        "SESSION_KEY_PASSWORD",
    )
    missing = [name for name in required if not properties.get(name)]
    if missing:
        parser.error("Missing signing properties: " + ", ".join(missing))

    keystore = Path(properties["SESSION_STORE_FILE"]).expanduser()
    if not keystore.is_absolute():
        keystore = properties_file.parent / keystore
    if not keystore.is_file():
        parser.error("The signing keystore does not exist at the configured path.")
    properties["SESSION_STORE_FILE"] = str(keystore.resolve())

    environment = os.environ.copy()
    for name in required:
        environment["ORG_GRADLE_PROJECT_" + name] = properties[name]

    root = Path(__file__).resolve().parents[1]
    wrapper = root / ("gradlew.bat" if os.name == "nt" else "gradlew")
    command = [str(wrapper), ":app:assemblePlayRelease", "-PxsessionRelease=true"]
    if not args.optimized:
        command.append("-PxsessionFastBuild=true")
    command.append("--console=plain")
    return subprocess.call(command, cwd=root, env=environment)


if __name__ == "__main__":
    raise SystemExit(main())
