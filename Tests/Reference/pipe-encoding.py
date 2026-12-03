"""Compare sequential and seekable CLI output with the FLAC 1.5.0 encoder."""
from pathlib import Path
import random
import re
import subprocess
import sys
import tempfile
import wave

from testbench import recovery_inputs
from benchmark import measure


def check_streaming_memory(program, directory):
    sizes = [16, 256]
    peaks = {"encode": [], "decode": []}
    output = directory / "silence.flac"
    raw = ["--force-raw-format", "--endian=little", "--sign=signed"]
    for size in sizes:
        with subprocess.Popen(["head", "-c", str(size * 1024**2), "/dev/zero"], stdout=subprocess.PIPE) as pcm:
            try:
                _, peak = measure([program, "-sfV", "-b16384", "--bps=8", "--channels=1", "--sample-rate=96000",
                                   *raw, "-o", output, "-"], stdin=pcm.stdout)
            finally:
                pcm.stdout.close()
            if pcm.wait():
                raise ValueError(f"Could not stream {size} MiB of PCM")
        peaks["encode"].append(peak)
        _, peak = measure([program, "-dcs", *raw, output])
        peaks["decode"].append(peak)
    for mode, (small, large) in peaks.items():
        print(f"Streaming {mode} peak RSS for {sizes} MiB of PCM: {small:.2f}, {large:.2f} MiB")
        # Retaining every Foundation buffer makes RSS grow by at least the extra input size.
        if large - small > (sizes[1] - sizes[0]) / 2:
            raise ValueError(f"Streaming {mode} retained PCM buffers as the input grew")


def check_diagnostics(programs, directory):
    raw = ["--force-raw-format", "--channels=1", "--bps=8", "--sample-rate=8000",
           "--endian=little", "--sign=signed"]
    pcm = bytes(range(100))
    with wave.open(str(directory / "tiny.wav"), "wb") as wav:
        wav.setparams((1, 1, 8000, 0, "NONE", ""))
        wav.writeframes(pcm)
    subprocess.run([programs[0], "-s", "tiny.wav"], cwd=directory, check=True)
    original = (directory / "tiny.flac").read_bytes()
    for name in ["no-total", "no-md5", "neither"]:
        data = bytearray(original)
        if name != "no-total":
            data[26:42] = bytes(16)
        if name != "no-md5":
            data[21] &= 0xf0
            data[22:26] = bytes(4)
        (directory / (name + ".flac")).write_bytes(data)
    (directory / "tagged.flac").write_bytes(b"ID3\x04\x00\x00\x00\x00\x00\x03abc" + original)
    cases = [
        ["-f", "tiny.wav"], ["-Vcf", "tiny.wav"], ["-sfwc", "tiny.wav"],
        ["-c", "--no-padding", *raw, "-"], ["-scw", *raw, "-"],
        ["-sfc", "--error-on-compression-fail", "tiny.wav"],
        ["-t", "tiny.flac"], ["-dfo", "out.wav", "tiny.flac"],
        ["-tw", "neither.flac"], ["-tsw", "neither.flac"], ["-tw", "no-total.flac"],
        ["-tcw", "no-md5.flac"], ["--totally-silent", "-t", "neither.flac"],
        ["-s", "--no-silent", "-t", "neither.flac"],
        ["-t", "tagged.flac"], ["-stw", "tagged.flac"],
    ]
    for args in cases:
        results = [subprocess.run([tool, *args], cwd=directory, input=pcm, capture_output=True)
                   for tool in programs]
        if any(getattr(results[0], key) != getattr(results[1], key)
               for key in ["returncode", "stdout", "stderr"]):
            raise ValueError(f"Command diagnostics differ for {args}: "
                             f"{results[0].stderr!r} / {results[1].stderr!r}")
    print(f"Matched stdout, stderr and exit status for {len(cases)} diagnostic cases.")



def check_decode_pipes(programs, root):
    formats = [[], ["--force-wave64-format"], ["--force-rf64-format"], ["--force-aiff-format"],
               ["--force-aiff-c-none-format"], ["--force-aiff-c-sowt-format"],
               ["--force-raw-format", "--endian=big", "--sign=signed"]]
    pcm = bytes(range(131))
    count = 0
    for ogg in [[], ["--ogg", "--serial-number=91"]]:
        for known in [True, False]:
            options = ["--channels=1", "--bps=8", "--sample-rate=8000", "--force-raw-format",
                       "--endian=little", "--sign=signed", "-T", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x0008"]
            if known:
                options.append("--input-size=131")
            encoded = subprocess.run([programs[0], "-cs", *options, *ogg, "-"], input=pcm,
                                     capture_output=True, check=True).stdout
            for fmt in formats:
                for dest in [[], ["-o", "out.pcm"]]:
                    for strict in [[], ["-w"]]:
                        results = []
                        for program in programs:
                            output = root / "out.pcm"
                            output.unlink(missing_ok=True)
                            args = [program, "-dsf", *(["--ogg"] if ogg else []), *fmt, *dest, *strict, "-"]
                            run = subprocess.run(args, cwd=root, input=encoded, capture_output=True)
                            # The original reopens the deleted output to patch its header after
                            # -w fails. The Swift tool discards its temporary file in one step.
                            stderr = run.stderr
                            if program == programs[0] and run.returncode and dest and strict and not known:
                                stderr = re.sub(rb"^ERROR, couldn't open file out\.pcm while fixing up "
                                                rb"[^\n]+: No such file or directory\n$", b"", stderr, flags=re.M)
                            results.append((run.returncode, run.stdout, stderr,
                                            output.read_bytes() if output.exists() else None))
                        if results[0] != results[1]:
                            raise ValueError(f"Decode difference for {ogg}, known={known}, {args[1:]}: "
                                             f"{[(r[0], len(r[1]), r[2], len(r[3] or b'')) for r in results]}")
                        count += 1
    print(f"Matched {count} sequential decoding cases across seven PCM outputs.")


def check_channel_layouts(programs, root):
    # Construct the input with the upstream tool so both encoders read the same PCM container.
    count = 0
    for mask in ["0x0008", "0x80000000", "0xF003"]:
        filename = root / "layout.flac"
        raw = ["--force-raw-format", "--channels=1", "--bps=16", "--sample-rate=44100",
               "--endian=little", "--sign=signed"]
        subprocess.run([programs[0], "-sf", *raw, "-T", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=" + mask,
                        "-o", filename, "-"], input=bytes(range(128)), check=True)
        for container in [[], ["--force-wave64-format"], ["--force-rf64-format"]]:
            wav = root / "layout.wav"
            subprocess.run([programs[0], "-dsf", *container, "-o", wav, filename], check=True)
            for source, opts in [
                (wav.name, []), ("-", ["--skip=3"]), (wav.name, ["-w"]),
                (wav.name, ["-T", "before=a", "-T", "waveformatextensible_channel_mask=0x0001",
                            "-T", "after=b", "-T", "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0xffff"]),
                (filename.name, ["-T", "TITLE=test"]), (filename.name, ["-w", "-T", "TITLE=test"]),
            ]:
                results = []
                for tool in programs:
                    out = root / "new.flac"
                    out.unlink(missing_ok=True)
                    run = subprocess.run([tool, "-sf", *opts, "-o", out.name, source], cwd=root,
                                         input=wav.read_bytes() if source == "-" else None, capture_output=True)
                    results.append((run.returncode, run.stderr, out.read_bytes() if out.exists() else None))
                if results[0] != results[1]:
                    raise ValueError(f"Speaker mask {mask}, {container}, {source}, {opts}: "
                                     f"{[(r[0], r[1], len(r[2] or b'')) for r in results]}")
                count += 1
    print(f"Matched {count} WAVE speaker-mask encoding and transcoding cases.")


def check_padding(programs, root):
    raw = ["--force-raw-format", "--channels=1", "--bps=8", "--endian=little", "--sign=signed"]
    count = 0
    for samples in [1199, 1200, 1201]:
        src = root / "padding.raw"
        src.write_bytes(bytes(samples))
        for options in [[], ["-P0"], ["-P-"], ["-P300"], ["--no-padding"]]:
            encoded = []
            for tool in programs:
                out = root / "padding.flac"
                subprocess.run([tool, "-sf", *raw, "--sample-rate=1", *options, "-o", out, src], check=True)
                encoded.append(out.read_bytes())
            if encoded[0] != encoded[1]:
                raise ValueError(f"Duration padding differs at {samples}s, {options}")
            count += 1
    # ReplayGain tag space is reserved even for a small user-selected padding block.
    for options in [[], ["-P8"], ["-P0"], ["-P300"]]:
        encoded = []
        for tool in programs:
            out = root / "gain.flac"
            run = subprocess.run([tool, "-sf", *raw, "--sample-rate=8000", "--replay-gain",
                                  *options, "-o", out, src], capture_output=True, check=True)
            encoded.append((out.read_bytes(), run.stderr))
        if encoded[0] != encoded[1]:
            raise ValueError(f"ReplayGain padding differs for {options}: "
                             f"{[(len(data), err) for data, err in encoded]}")
        count += 1
    print(f"Matched {count} duration and ReplayGain padding cases.")


def check_recovery(programs, root):
    count = 0
    for path in recovery_inputs(programs[0], root):
        for options in [["-tsF"], ["-dsFc", "--force-raw-format", "--endian=little", "--sign=signed"]]:
            results = [subprocess.run([tool, *options, path], capture_output=True) for tool in programs]
            if any(getattr(results[0], key) != getattr(results[1], key) for key in ["returncode", "stdout", "stderr"]):
                raise ValueError(f"CLI recovery differs for {path.name}, {options}")
            count += 1
    print(f"Matched recovered PCM, diagnostics and exit statuses for {count} damaged-stream commands.")


def main(reference, swift):
    programs = [Path(p).resolve() for p in [reference, swift]]
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        check_streaming_memory(programs[1], root)
        check_diagnostics(programs, root)
        check_decode_pipes(programs, root)
        check_channel_layouts(programs, root)
        check_padding(programs, root)
        check_recovery(programs, root)
        count = 0
        for pcm in [bytes(250), bytes(16384), random.Random(1453).randbytes(18944)]:
            (root / "input.raw").write_bytes(pcm)
            with wave.open(str(root / "input.wav"), "wb") as wav:
                wav.setparams((1, 1, 44100, 0, "NONE", "not compressed"))
                wav.writeframes(bytes(x ^ 128 for x in pcm))
            raw = ["--force-raw-format", "--channels=1", "--bps=8", "--sample-rate=44100",
                   "--endian=little", "--sign=signed"]
            for container in [[], ["--ogg", "--serial-number=731"]]:
                for path, flags, stdin in [
                    ("input.raw", raw, None), ("-", raw, pcm),
                    ("-", raw + [f"--input-size={len(pcm)}"], pcm), ("input.wav", [], None),
                    ("-", [], (root / "input.wav").read_bytes()),
                ]:
                    for dest in [[], ["-c"]]:
                        for options in [[], ["--no-padding", "-S", "X"]]:
                            results = []
                            for index, program in enumerate(programs):
                                output = root / f"encoded-{index}.flac"
                                output.unlink(missing_ok=True)
                                args = [program, "-f", "-s", "--error-on-compression-fail", *flags,
                                        *options, *container, *(dest or ["-o", output]), path]
                                run = subprocess.run(args, cwd=root, input=stdin, capture_output=True)
                                data = run.stdout if dest else output.read_bytes()
                                ratio = re.search(rb"Compression failed \(ratio ([\d.]+)", run.stderr)
                                results.append((run.returncode, ratio[1] if ratio else None, data))
                            if results[0] != results[1]:
                                details = [(status, ratio, len(data)) for status, ratio, data in results]
                                raise ValueError(f"PCM {len(pcm)}, {args[1:]}: {details}, "
                                                 f"bytes match: {results[0][2] == results[1][2]}")
                            count += 1
        print(f"Matched {count} native/Ogg streams, exit statuses and compression-failure ratios.")


if __name__ == "__main__":
    main(*sys.argv[1:])
