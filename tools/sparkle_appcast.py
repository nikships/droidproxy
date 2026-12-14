"""Sign the macOS release and add verified, direct-to-latest Sparkle patches."""

import os
import plistlib
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from email.utils import formatdate
from pathlib import Path

REPO = os.environ["GITHUB_REPOSITORY"]
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
BIN = Path("src/.build/artifacts/sparkle/Sparkle/bin")
APP = Path("DroidProxy.app")
ARCHIVE = Path("sparkle-release/DroidProxy-arm64.zip")
FEED = Path("appcast.xml")


def sign_update(key, *args):
    return subprocess.check_output(
        [BIN / "sign_update", "--ed-key-file", "-", *args], input=key, text=True
    ).strip()


def enclosure(path, prefix, key):
    return ET.Element("enclosure", {
        "url": prefix + path.name,
        "type": "application/octet-stream",
        "sparkle:edSignature": sign_update(key, "-p", path),
        "length": str(path.stat().st_size),
    })


def delta(item, prefix, key):
    version = item.findtext(SPARKLE + "shortVersionString")
    build = item.findtext(SPARKLE + "version")
    full = item.find("enclosure")
    signature = full.get(SPARKLE + "edSignature") if full is not None else None
    if not (version and build and build.isdecimal() and signature):
        print(f"::warning::Skipping incomplete Sparkle base v{version}")
        return None
    with tempfile.TemporaryDirectory(dir=".") as directory:
        root = Path(directory)
        old = root / APP
        patched = root / "patched.app"
        patch = root / f"DroidProxy-arm64-from-{build}.delta"
        try:
            subprocess.run([
                "gh", "release", "download", f"v{version}", "--repo", REPO,
                "--pattern", ARCHIVE.name, "--dir", root,
            ], check=True, timeout=90)
            archive = root / ARCHIVE.name
            sign_update(key, "--verify", archive, signature)
            subprocess.run(["ditto", "-x", "-k", archive, root], check=True)
            info = plistlib.loads((old / "Contents/Info.plist").read_bytes())
            if info.get("CFBundleVersion") != build:
                raise ValueError("archive build does not match the appcast")

            # Format 4 requires Sparkle 2.7 or later. All recent releases ship 2.9.
            subprocess.run([BIN / "BinaryDelta", "create", "--version", "4", old, APP, patch],
                           check=True, timeout=300)
            if patch.stat().st_size >= ARCHIVE.stat().st_size:
                raise ValueError("patch is not smaller than the full ZIP")
            subprocess.run([BIN / "BinaryDelta", "apply", old, patched, patch], check=True)
            subprocess.run(["codesign", "--verify", "--deep", "--strict", patched], check=True)
            entry = enclosure(patch, prefix, key)
            entry.set("sparkle:deltaFrom", build)
            patch.replace(ARCHIVE.parent / patch.name)
            print(f"v{version}: {entry.get('length')} bytes from build {build}")
            return entry
        except (OSError, subprocess.SubprocessError, ValueError) as error:
            print(f"::warning::Skipping patch from v{version}: {error}")
            return None


def main():
    key = os.environ.pop("SPARKLE_PRIVATE_KEY").strip() + "\n"
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    prefix = f"https://github.com/{REPO}/releases/download/v{version}/"
    feed = FEED.read_text()
    previous = ET.fromstring(feed).findall("channel/item")[:3]
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {version}"
    ET.SubElement(item, "sparkle:version").text = info["CFBundleVersion"]
    ET.SubElement(item, "sparkle:shortVersionString").text = version
    ET.SubElement(item, "sparkle:minimumSystemVersion").text = info["LSMinimumSystemVersion"]
    ET.SubElement(item, "pubDate").text = formatdate(usegmt=True)
    item.append(enclosure(ARCHIVE, prefix, key))

    with ThreadPoolExecutor(max_workers=2) as pool:
        results = pool.map(lambda base: delta(base, prefix, key), previous)
        patches = [patch for patch in results if patch is not None]
    if patches:
        ET.SubElement(item, "sparkle:deltas").extend(patches)

    # Keep historical items byte-for-byte intact instead of reformatting the feed.
    ET.indent(item, level=2)
    before, marker, after = feed.partition("</language>")
    if not marker:
        raise ValueError("missing appcast language element")
    updated = before + marker + "\n    " + ET.tostring(item, encoding="unicode") + after
    ET.fromstring(updated)
    FEED.write_text(updated)


if __name__ == "__main__":
    main()
