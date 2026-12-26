"""Verify local dSYMs against the exact packaged executable and Now Playing adapter."""
import argparse
from pathlib import Path
import re
import subprocess


def uuids(text):
    values = {}
    for line in text.splitlines():
        match = re.fullmatch(r"UUID: ([\da-fA-F]{8}-(?:[\da-fA-F]{4}-){3}[\da-fA-F]{12}) \(([\w]+)\) .+", line)
        if not match or match[2] in values:
            return {}
        values[match[2]] = match[1].upper()
    return values


def matching(binary, symbols):
    identifiers = uuids(binary)
    return bool(identifiers) and identifiers == uuids(symbols)


def inspect(path):
    return subprocess.check_output(["xcrun", "dwarfdump", "--uuid", str(path)], text=True, timeout=60)


def verify(app, build):
    for relative in ("MacOS/Zenith", "Frameworks/libZenithNowPlayingAdapter.dylib"):
        binary = app / "Contents" / relative
        debug = build / (binary.name + ".dSYM") / "Contents/Resources/DWARF" / binary.name
        listing = inspect(binary)
        if not matching(listing, inspect(debug)):
            raise ValueError(f"Symbol UUID mismatch for {binary.name}")
        subprocess.run(["xcrun", "dwarfdump", "--verify", str(debug)], check=True,
                       stdout=subprocess.DEVNULL, timeout=300)
        print(binary.name, uuids(listing))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("build", type=Path)
    args = parser.parse_args()
    verify(args.app, args.build)
