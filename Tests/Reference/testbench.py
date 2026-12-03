"""Exercise each pinned IETF vector with the Swift flac test mode."""
import argparse
import pathlib
import subprocess
import sys
import tempfile


def build_clients(work, paths):
    source = pathlib.Path(__file__).with_name("corpus-pcm.c")
    headers = source.resolve().parents[2] / "Native/Sources/CFLAC/include"
    reference, ogg, native = [path.resolve() for path in paths]
    binaries = [work / "upstream", work / "swift"]
    for binary, libraries in zip(binaries, [[reference, ogg, "-lm", "-lpthread"],
                                            [f"-L{native}", "-lFLACC", f"-Wl,-rpath,{native}"]]):
        subprocess.run(["cc", "-std=c11", f"-I{headers}", source, *libraries, "-o", binary], check=True)
    return binaries


def compare_pcm(path, clients, work):
    outputs = [work / "expected.pcm", work / "actual.pcm"]
    for client, filename in zip(clients, outputs):
        with filename.open("wb") as output:
            options = ["--allow-leading-junk"] if path.name == "11 - file starting with unparsable data.flac" else []
            subprocess.run([client, path, *options], stdout=output, check=True)
    with outputs[0].open("rb") as expected, outputs[1].open("rb") as actual:
        offset = 0
        while True:
            a, b = expected.read(1 << 20), actual.read(1 << 20)
            if a != b:
                difference = next((i for i, pair in enumerate(zip(a, b)) if pair[0] != pair[1]),
                                  min(len(a), len(b)))
                raise ValueError(f"{path.name}: frame description or PCM differs at byte {offset + difference}")
            if not a:
                return
            offset += len(a)


def run(binary, corpus, clients, work):
    failures = []
    for group in ("subset", "uncommon", "faulty"):
        files = sorted((corpus / group).glob("*.flac"))
        if not files:
            sys.exit(f"missing {group} corpus")
        for path in files:
            result = subprocess.run([binary.resolve(), "-t", path], capture_output=True)
            if (result.returncode == 0) != (group != "faulty") or result.returncode < 0:
                failures.append(f"{group}/{path.name}: status {result.returncode} {result.stderr.decode(errors='replace')}")
            elif clients and group != "faulty":
                compare_pcm(path, clients, work)
        suffix = " with byte-identical frame descriptions and PCM" if clients and group != "faulty" else ""
        print(f"{group}: exercised {len(files)} files{suffix}", flush=True)
    if failures:
        sys.exit("\n".join(failures))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=pathlib.Path)
    parser.add_argument("corpus", type=pathlib.Path)
    parser.add_argument("--pcm-libraries", nargs=3, type=pathlib.Path,
                        metavar=("REFERENCE_FLAC", "REFERENCE_OGG", "SWIFT_LIBRARY_DIRECTORY"))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        work = pathlib.Path(directory)
        run(args.binary, args.corpus, build_clients(work, args.pcm_libraries) if args.pcm_libraries else [], work)
