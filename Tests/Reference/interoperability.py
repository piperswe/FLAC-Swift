"""Cross-decode both encoders and compare deterministic native bitstreams."""
from pathlib import Path
import argparse
import hashlib
import math
import random
import subprocess
import sys
import tempfile


def run(binary, *args, data=None):
    return subprocess.run([binary, *args], check=True, input=data, stdout=subprocess.PIPE).stdout


def pcm_cases():
    for depth, channels, length in [(8, 1, 63), (16, 2, 4410), (24, 4, 4097), (32, 2, 4811)]:
        rng = random.Random(depth)
        limit = 1 << (depth - 1)
        raw = bytearray()
        for i in range(length):
            base = ((i * 907 + (i // 10) * 31) % (2 * limit)) - limit
            for c in range(channels):
                sample = max(-limit, min(limit - 1, base + c * rng.randrange(-31, 32)))
                raw.extend(sample.to_bytes(depth // 8, "little", signed=True))
        yield "ramp", depth, channels, raw

    for signal in ["noise", "smooth", "stereo", "mixed", "steps"]:
        for depth in [8, 16, 24, 32]:
            limit = 1 << (depth - 1)
            rng = random.Random(95 + depth)
            raw = bytearray()
            for i in range(12289):
                tone = round(limit * 0.41 * (math.cos(i / 8.1) + math.sin(i / 57)))
                for c in range(2):
                    if signal == "noise":
                        sample = rng.randrange(-limit, limit)
                    elif signal == "smooth":
                        sample = tone + (i * 47 + c * 511) % max(2, limit // 123)
                    elif signal == "stereo":
                        sample = tone if c == 0 else (i % 63) * limit // 63
                    elif signal == "steps":
                        sample = int((i // 14 % 15 - 7) * limit * 0.096)
                    elif i < 4095:
                        sample = tone
                    elif i < 9000:
                        sample = rng.randrange(-limit, limit) if c else i % 71
                    else:
                        sample = 1 - limit
                    raw.extend(sample.to_bytes(depth // 8, "little", signed=True))
            yield signal, depth, 2, raw


def verify(reference, swift, directory, compare):
    count = 0
    different = []
    for signal, depth, channels, raw in pcm_cases():
        pcm = directory / "source.raw"
        pcm.write_bytes(raw)
        for level in range(9):
            args = [f"-{level}", "-s", "-f", "--no-padding", "--no-seektable", "--force-raw-format",
                    "--endian=little", "--sign=signed", f"--channels={channels}", f"--bps={depth}", "--sample-rate=44100"]
            files = [directory / "ref.flac", directory / "swift.flac"]
            for enc, output in zip((reference, swift), files):
                run(enc, *args, "-o", output, pcm)
            for dec, path in zip((swift, reference), files):
                if run(dec, "-dcs", "--force-raw-format", "--endian=little", "--sign=signed", path) != raw:
                    raise ValueError(f"PCM difference: {signal}, {depth} bits, {channels} channels, level {level}")
            if not compare(f"{signal}-{depth}-{channels}-{level}.flac", files):
                different.append((signal, depth, channels, level))
            count += 1
    print(f"Verified {count} bidirectional PCM cases and {count - len(different)}/{count} encoded byte comparisons.")
    if different:
        sys.exit(f"Encoder differences (signal, depth, channels, preset): {different}")


def verify_ietf(reference, swift, corpus, work, compare):
    # Include 12-, 15- and 20-bit PCM, mono through 7.1 channel layouts,
    # high-resolution recordings and the predictor overflow checks.
    cases = {
        "subset": [1, 22, 23, 28, 33, 37, 38, 39, 40, 41, 42, 43, 44, 60, 61, 62, 63],
        "uncommon": [5, 7],
    }
    source = work / "source.wav"
    encoded = [work / "reference.flac", work / "swift.flac"]
    decoded = work / "decoded.wav"
    count = 0
    for group, numbers in cases.items():
        for number in numbers:
            fixture, = (corpus / group).glob(f"{number:02} - *.flac")
            # A short final block follows several complete blocks at every preset.
            run(reference, "-dsf", "--until=16385", "-o", source, fixture)
            pcm = source.read_bytes()
            options = ["--lax"] if group == "uncommon" and number == 7 else []
            for level in range(9):
                for encoder, decoder, path in zip((reference, swift), (swift, reference), encoded):
                    run(encoder, "-sf", f"-{level}", *options, "--no-padding", "--no-seektable", "-o", path, source)
                    run(decoder, "-dsf", "-o", decoded, path)
                    if decoded.read_bytes() != pcm:
                        raise ValueError(f"Decoded WAVE differs for {fixture.name}, preset {level}, {decoder}")
                if not compare(f"{group}-{number:02}-{level}.flac", encoded):
                    raise ValueError(f"Encoded bytes differ for {fixture.name}, preset {level}")
                count += 1
    print(f"Verified {count} byte-identical IETF audio encodes and both cross-decodes.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("swift", type=Path)
    parser.add_argument("--ietf", type=Path)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--pinned-bytes", action="store_true",
                       help="Use the pinned Linux hashes for bytes and the local C codec for cross-decoding")
    modes.add_argument("--write-reference-hashes", type=Path,
                       help="Write hashes from a matching scalar reference and Swift run")
    args = parser.parse_args()
    if args.write_reference_hashes and not args.ietf:
        parser.error("--write-reference-hashes requires the complete --ietf corpus")
    manifest = Path(__file__).with_name("encoder-linux-x86_64.sha256")
    expected = {name: digest for digest, name in (line.split() for line in manifest.read_text().splitlines())}
    recorded = {}

    def compare(name, files):
        result = files[1].read_bytes()
        digest = hashlib.sha256(result).hexdigest()
        if not args.pinned_bytes and result != files[0].read_bytes():
            return False
        recorded[name] = digest
        return args.write_reference_hashes is not None or expected[name] == digest

    with tempfile.TemporaryDirectory() as work:
        verify(args.reference.resolve(), args.swift.resolve(), Path(work), compare)
        if args.ietf:
            verify_ietf(args.reference.resolve(), args.swift.resolve(), args.ietf, Path(work), compare)
    if args.write_reference_hashes:
        args.write_reference_hashes.write_text("".join(f"{recorded[name]}  {name}\n" for name in sorted(recorded)))
    elif args.ietf and recorded.keys() != expected.keys():
        raise ValueError("The interoperability cases differ from the pinned Linux inventory")
