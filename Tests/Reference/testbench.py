"""Exercise each pinned IETF vector with the Swift flac test mode."""
import argparse
import pathlib
import shutil
import subprocess
import sys
import tempfile


def build_clients(work, paths):
    source = pathlib.Path(__file__).with_name("corpus-pcm.c")
    headers = source.resolve().parents[2] / "Native/Sources/CFLAC/include"
    reference, ogg, native = [path.resolve() for path in paths]
    binaries = [work / "upstream", work / "swift"]
    compiler = shutil.which("cc") or "clang"
    for binary, libraries in zip(binaries, [[reference, ogg, "-lm", "-lpthread"],
                                            [f"-L{native}", "-lFLACC", f"-Wl,-rpath,{native}"]]):
        subprocess.run([compiler, "-std=c11", f"-I{headers}", source, *libraries, "-o", binary], check=True)
    return binaries


def compare_pcm(path, clients, work, options=()):
    outputs = [work / "expected.pcm", work / "actual.pcm"]
    for client, filename in zip(clients, outputs):
        with filename.open("wb") as output:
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


def recovery_inputs(binary, work):
    raw = work / "signal.raw"
    raw.write_bytes(bytes(range(95)))
    path = work / "signal.flac"
    subprocess.run([binary, "-0sf", "-b16", "--force-raw-format", "--endian=little", "--sign=signed",
                    "--bps=8", "--sample-rate=44100", "--channels=1", "--no-padding", "--no-seektable",
                    "-o", path, raw], check=True)
    data = path.read_bytes()
    starts = [i for i in range(len(data)) if data[i:i + 2] == b"\xff\xf8"]
    if len(starts) != 6:
        raise ValueError("Unexpected frame structure in recovery input")
    def flip(index):
        return data[:index] + bytes([data[index] ^ 1]) + data[index + 1:]
    cases = {
        "header-crc": flip(starts[1] + 5), "frame-crc": flip(starts[2] - 1),
        "missing": data[:starts[1]] + data[starts[2]:],
        "prefix": data[:starts[0]] + b"junk" + data[starts[0]:],
        "short-tail": data[:-3], "no-tail": data[:starts[-1]],
        "missing-first": data[:starts[0]] + data[starts[1]:], "first-crc": flip(starts[1] - 1),
    }
    for name, encoded in cases.items():
        damaged = work / (name + ".flac")
        damaged.write_bytes(encoded)
        yield damaged


def check_recovery(binary, clients, work):
    cases = list(recovery_inputs(binary, work))
    for damaged in cases:
        compare_pcm(damaged, clients, work, ["--trace-recovery"])
    print(f"Matched ordered error callbacks, frames, final state and MD5 status for {len(cases)} recovery cases.")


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
                options = ["--allow-leading-junk"] if path.name == "11 - file starting with unparsable data.flac" else []
                compare_pcm(path, clients, work, options)
        suffix = " with byte-identical frame descriptions and PCM" if clients and group != "faulty" else ""
        print(f"{group}: exercised {len(files)} files{suffix}", flush=True)
    if failures:
        sys.exit("\n".join(failures))
    if clients:
        check_recovery(binary.resolve(), clients, work)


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
