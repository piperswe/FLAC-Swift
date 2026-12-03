"""Exercise each pinned IETF vector with the Swift flac test mode."""
import pathlib
import subprocess
import sys


def main():
    binary, corpus = map(pathlib.Path, sys.argv[1:])
    failures = []
    for group in ("subset", "uncommon", "faulty"):
        files = sorted((corpus / group).glob("*.flac"))
        if not files:
            sys.exit(f"missing {group} corpus")
        for path in files:
            result = subprocess.run([binary.resolve(), "-t", path], capture_output=True)
            if (result.returncode == 0) != (group != "faulty") or result.returncode < 0:
                failures.append(f"{group}/{path.name}: status {result.returncode} {result.stderr.decode(errors='replace')}")
        print(f"{group}: exercised {len(files)} files", flush=True)
    if failures:
        sys.exit("\n".join(failures))


if __name__ == "__main__":
    main()
