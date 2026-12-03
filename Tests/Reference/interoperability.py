"""Cross-decode both encoders and compare deterministic native bitstreams."""
from pathlib import Path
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


def verify(reference, swift, directory):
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
            if files[0].read_bytes() != files[1].read_bytes():
                different.append((signal, depth, channels, level))
            count += 1
    print(f"Verified {count} bidirectional PCM cases and {count - len(different)}/{count} encoded byte comparisons.")
    if different:
        sys.exit(f"Encoder differences (signal, depth, channels, preset): {different}")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        verify(*map(lambda x: str(Path(x).resolve()), sys.argv[1:]), Path(work))
