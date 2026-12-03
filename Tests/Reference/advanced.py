"""Verify frame settings, fixed-serial Ogg, and ordered worker output against FLAC 1.5.0."""
from pathlib import Path
import hashlib
import struct
import subprocess
import sys
import tempfile

SETTINGS = {
    "fixed": ["-2", "-b", "512", "-r", "2,4"],
    "exhaustive": ["-5", "-e", "-l", "12", "-q", "12"],
    "precision": ["-8", "-p", "-b", "1152"],
    "independent": ["-5", "--no-mid-side"],
    "clustered": ["-8sVb576", "-l4", "-7", "--no-seekt"],
    "stereo-order": ["-1", "-Mm", "-S1", "--no-seektable", "-S2"],
    "disable-adaptive": ["-8M", "--no-adaptive-mid-side"],
    "adaptive": ["-5", "-M"],
    "subdivide": ["-8", "-A", "subdivide_tukey(3/0.25)"],
    "multiple-windows": ["-7", "-A", "hann;welch;gauss(0.3)"],
    "partial": ["-8", "-A", "partial_tukey(3/0.2/0.3);punchout_tukey(3)"],
    "ogg": ["-5", "--ogg", "--serial-number=123456"],
}


def verify(reference, swift):
    failures = []
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        source = root / "source.raw"
        subprocess.run([sys.executable, Path(__file__).with_name("corpus.py"), source], check=True)
        pcm = source.read_bytes()
        raw = ["--force-raw-format", "--endian=little", "--sign=signed"]
        options = ["-sf", "--no-seektable", "--no-padding", "--sample-rate=44100", "--bps=16", "--channels=2", *raw]
        settings_to_check = [(name, settings, pcm) for name, settings in SETTINGS.items()]
        # Change which independent and decorrelated channels are constant between frames.
        constant_pcm = bytearray()
        for i in range(4 * 4096 + 17):
            ramp = i % 19 - 9
            channels = [(8, 8), (1, 3), (8, ramp), (ramp, 8)][i // 4096 % 4]
            constant_pcm.extend(struct.pack("<hh", *channels))
        for mode in ["-m", "-M", "--no-mid-side"]:
            settings_to_check.append(("limit-min-bitrate/" + mode, ["-5", mode, "--limit-min-bitrate"], constant_pcm))
        for name, settings, input_pcm in settings_to_check:
            source.write_bytes(input_pcm)
            path = root / ("output.oga" if name == "ogg" else "output.flac")
            subprocess.run([reference, *options, *settings, "-o", path, source], check=True)
            expected = path.read_bytes()
            for binary, decoder, workers in [(swift, reference, 1), (swift, reference, 4), (reference, swift, 4)]:
                subprocess.run([binary, *options, *settings, f"--threads={workers}", "-o", path, source], check=True)
                result = subprocess.run([decoder, "-dcs", *raw, path], stdout=subprocess.PIPE, check=True)
                if result.stdout != input_pcm or path.read_bytes() != expected:
                    failures.append((name, str(binary), workers, "PCM" if result.stdout != input_pcm else "bytes"))
            print(name, hashlib.sha256(expected).hexdigest())
    if failures:
        sys.exit(f"Advanced setting differences: {failures}")


if __name__ == "__main__":
    verify(*[Path(arg).resolve() for arg in sys.argv[1:]])
