"""Compare ReplayGain synthesis samples from native and Ogg FLAC to the release CLI."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def compare(reference, candidate, flags, case):
    expected, actual = [subprocess.run([tool, *flags], check=True, capture_output=True).stdout
                        for tool in (reference, candidate)]
    if actual != expected:
        first = next((i for i, pair in enumerate(zip(actual, expected)) if pair[0] != pair[1]),
                     min(len(actual), len(expected)))
        raise SystemExit(f"{case}: first mismatch at byte {first}")


def main():
    reference, candidate = [Path(tool).resolve() for tool in sys.argv[1:3]]
    count = 0
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        pcm = root / "source.raw"
        for bits in (8, 16, 24):
            values = [(i * 29053 + (i // 13) ** 2) % (1 << bits) - (1 << (bits - 1)) for i in range(24000)]
            pcm.write_bytes(b"".join(v.to_bytes(bits // 8, "little", signed=True) for v in values))
            for ogg in (False, True):
                source = root / ("source.oga" if ogg else "source.flac")
                flags = ["--ogg", "--serial-number=17"] if ogg else []
                subprocess.run([reference, "-fs", "-b576", "--force-raw-format", "--endian=little",
                                "--sign=signed", "--channels=2", "--sample-rate=44100", f"--bps={bits}",
                                "-T", "REPLAYGAIN_TRACK_GAIN=-3.50 dB", "-T", "REPLAYGAIN_TRACK_PEAK=0.97",
                                "-T", "REPLAYGAIN_ALBUM_GAIN=+6.25 dB", "-T", "REPLAYGAIN_ALBUM_PEAK=1.0",
                                *flags, "-o", source, pcm], check=True)
                for spec in ("", "=0t", "=3al", "=3aL", "=-3tn1", "=0tn2", "=2aLn3"):
                    flags = ["-dcs", "--force-raw-format", "--endian=little", "--sign=signed",
                             "--apply-replaygain-which-is-not-lossless" + spec, source]
                    compare(reference, candidate, flags, (bits, ogg, spec))
                    count += 1
                flags = ["-dcs", "--force-raw-format", "--endian=little", "--sign=signed",
                         "--apply-replaygain-which-is-not-lossless=-2tn2"]
                compare(reference, candidate, [*flags, "--skip=119", "--until=917", source],
                        (bits, ogg, "range"))
                other = root / ("second" + source.suffix)
                shutil.copyfile(source, other)
                compare(reference, candidate, [*flags, source, other], (bits, ogg, "two files"))
                count += 2
        if len(sys.argv) == 4:
            corpus = Path(sys.argv[3])
            metaflac = reference.with_name("metaflac")
            if not metaflac.is_file():
                metaflac = reference.parent.parent / "metaflac/metaflac"
            for number in ("22", "37"):
                original = next(corpus.rglob(number + " - * bit per sample.flac"))
                source = root / original.name
                shutil.copyfile(original, source)
                subprocess.run([metaflac, "--set-tag=REPLAYGAIN_TRACK_GAIN=-3.50 dB",
                                "--set-tag=REPLAYGAIN_TRACK_PEAK=0.97", source], check=True)
                for spec in ("0t", "0tn1", "3tLn3"):
                    compare(reference, candidate, ["-dcs", "--apply-replaygain-which-is-not-lossless=" + spec,
                                                  source], (original.name, spec))
                    count += 1
    print(f"Matched every sample in {count} ReplayGain synthesis comparisons.")


if __name__ == "__main__":
    main()
