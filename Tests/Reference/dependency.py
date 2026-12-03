"""Resolve a clean downstream package and check the selector in the consumer's lockfile."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import struct
import wave


def verify(mode):
    root = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory() as temporary:
        work = Path(temporary)
        package = work / "consumer"
        shutil.copytree(root / "Examples" / "Sources", package / "Sources")
        manifest = (root / "Examples/Package.swift").read_text()
        # Exercise the checkout being verified. The Ogg edge must resolve over Git.
        manifest = manifest.replace('path: ".."', "path: " + json.dumps(str(root)))
        (package / "Package.swift").write_text(manifest)
        command = ["swift", "package", "--package-path", package, "--cache-path", work / "cache",
                   "--scratch-path", work / "build"]
        subprocess.run(command + ["resolve"], check=True)
        lock = json.loads((package / "Package.resolved").read_text())["pins"]
        pin = next(item for item in lock if item["identity"] == "ogg-swift")
        if pin["kind"] != "remoteSourceControl" or pin["location"].removesuffix(".git") != "https://github.com/piperswe/Ogg-Swift":
            raise ValueError(f"Unexpected Ogg source: {pin}")
        if mode == "release":
            version = pin["state"].get("version")
            if not version:
                raise ValueError("The release requires a semantic version in the consumer lockfile")
            names = ["refs/tags/" + version, "refs/tags/v" + version]
            listing = subprocess.check_output(["git", "ls-remote", "--exit-code", "--tags", pin["location"],
                                               *names, *(name + "^{}" for name in names)], text=True)
            tags = {ref: sha for sha, ref in (line.split() for line in listing.splitlines())}
            commits = {tags.get(name + "^{}", tags[name]) for name in names if name in tags}
            if pin["state"]["revision"] not in commits:
                raise ValueError(f"Ogg {version} does not tag the resolved revision {pin['state']['revision']}")
        elif mode == "pinned":
            expected = next(item for item in json.loads((root / "Package.resolved").read_text())["pins"]
                            if item["identity"] == "ogg-swift")
            if pin["state"] != expected["state"]:
                raise ValueError(f"Downstream Ogg resolution differs: {pin['state']}")
        else:
            raise ValueError(mode)
        subprocess.run(["swift", "build", "--package-path", package, "--scratch-path", work / "build",
                        "--cache-path", work / "cache", "-c", "release"], check=True)
        binaries = work / "build/release"
        subprocess.run([binaries / "roundtrip"], check=True)
        source = work / "source.wav"
        with wave.open(str(source), "wb") as wav:
            wav.setparams((2, 2, 44100, 0, "NONE", "not compressed"))
            wav.writeframes(b"".join(struct.pack("<hh", i - 4096, 4096 - i) for i in range(8193)))
        encoded, decoded = work / "output.flac", work / "decoded.wav"
        subprocess.run([binaries / "encode-file", source, encoded], check=True)
        subprocess.run([binaries / "decode-file", encoded, decoded], check=True)
        if decoded.read_bytes() != source.read_bytes():
            raise ValueError("The file examples differ from the input WAVE")
        print(f"Consumer resolved {pin['location']} at {pin['state']}")


if __name__ == "__main__":
    verify(sys.argv[1])
