"""Time edits to megacorp's packages with Penance and with haskell.nix.

Both sides build the same components of the same edited files. Every repeat makes a new
edit, so none can come from the store, and a repeat that builds nothing fails the run.
"""

import argparse
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
SIDES = ["penance", "haskell-nix"]
FFTW = "vector-fftw/Numeric/FFT/Vector/"
LEAF = FFTW + "Invertible/Multi.hs"
TEST_OPTIONS = "ghc-options: -Wall -threaded"


def replace(file, pattern, new):
    def edit(directory, salt):
        path = directory / file
        old = path.read_text()
        text, count = re.subn(pattern, lambda _: new.replace("SALT", salt), old, count=1)
        assert count == 1 and text != old, (file, pattern)
        path.write_text(text)

    return edit


def append(file, new):
    def edit(directory, salt):
        with open(directory / file, "a") as handle:
            handle.write(new.replace("SALT", salt))

    return edit


def together(*edits):
    def edit(directory, salt):
        for each in edits:
            each(directory, salt)

    return edit


foreign_library = replace("foreign-lib-standalone-hello/clib/Hello.hs", r'"hello[^"]*"', '"hello SALT"')
splice = replace("haskell-build-acid/clib/GenAcid.hs", r"sin [^|]*\|\]", "sin (x * 1.SALT) |]")
hub = replace(FFTW + "Base.hsc", r"scaleByD s \(x:\+y\) = .*", "scaleByD s (x:+y) = s*x*1.SALT :+ s*y")
leaf = replace(
    LEAF,
    r"idft = U.idft \{normalizationND = \\ns -> constMultOutput \$ \S+ /",
    r"idft = U.idft {normalizationND = \ns -> constMultOutput $ 1.SALT /",
)
export = together(
    replace(LEAF, r"        idft,\n", "        idft,\n        benchSALT,\n"),
    append(LEAF, "\nbenchSALT :: Int\nbenchSALT = 1\n"),
)


def everything(directory, salt):
    together(foreign_library, splice, hub, leaf)(directory, salt)
    for suffix in ("*.hs", "*.hsc"):
        for path in directory.rglob(suffix):
            append(path.relative_to(directory), "\n-- SALT\n")(directory, salt)


SCENARIOS = {
    "cold-local": everything,
    "no-op": lambda _directory, _salt: None,
    "foreign-library": foreign_library,
    "splice": splice,
    "body-leaf": leaf,
    "export-leaf": export,
    "body-hub": hub,
    "type-error": append(LEAF, '\nbrokenSALT :: Int\nbrokenSALT = "no"\n'),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repeat", type=int, default=3)
    parser.add_argument("--scenarios", help="comma-separated; default all of: " + ", ".join(SCENARIOS))
    parser.add_argument(
        "--equal-work",
        action="store_true",
        help="compile the tests with -O1 and libraries also as shared ones on both sides, as only haskell.nix does by default",
    )
    parser.add_argument("--results", type=Path, default=Path(".penance/bench-results/megacorp"))
    options = parser.parse_args()
    chosen = options.scenarios.split(",") if options.scenarios else list(SCENARIOS)
    unknown = [name for name in chosen if name not in SCENARIOS]
    if unknown or options.repeat < 1:
        parser.error(f"unknown scenarios: {', '.join(unknown)}" if unknown else "--repeat must be at least 1")

    nix = os.environ.get("PENANCE_NIX_BIN", "nix")
    logs = options.results / "logs"
    logs.mkdir(parents=True, exist_ok=True)
    common = ["--impure", "--file", str(HERE / "default.nix")]
    if "PENANCE_BENCH_FLAKE" in os.environ:
        common += ["--argstr", "penance", os.environ["PENANCE_BENCH_FLAKE"]]

    # Asking binary caches about each edit would add the same delay to every build.
    offline = os.environ | {"NIX_CONFIG": os.environ.get("NIX_CONFIG", "") + "\nsubstituters =\n"}

    def build(side, sources, log, environment=offline):
        command = [nix, "build", *common, side, "--no-link", "-L", "--arg", "sources", str(sources)]
        if options.equal_work and side == "penance":
            command += ["--arg", "sharedLibraries", "true"]
        start = time.monotonic()
        with open(log, "w") as handle:
            status = subprocess.run(command, stdout=handle, stderr=subprocess.STDOUT, env=environment).returncode
        elapsed = time.monotonic() - start
        text = Path(log).read_text(errors="replace")
        return elapsed, status, len(re.findall(r"^building '", text, re.M)), text

    pinned = subprocess.run(
        [nix, "build", *common, "sources", "--no-link", "--print-out-paths"], check=True, stdout=subprocess.PIPE, text=True
    ).stdout.strip()

    times = {}
    failed = False
    with tempfile.TemporaryDirectory(prefix="penance-megacorp.") as temporary:
        work = {}
        for side in SIDES:
            work[side] = Path(temporary) / side
            shutil.copytree(pinned, work[side])
            for path in [work[side], *work[side].rglob("*")]:
                path.chmod(path.stat().st_mode | 0o200)
            if options.equal_work:
                replace("vector-fftw/vector-fftw.cabal", TEST_OPTIONS, TEST_OPTIONS + " -O1")(work[side], "")
            print(f"{side}: building dependencies and tools; the first time takes long", flush=True)
            _, status, _, text = build(side, work[side], logs / f"dependencies-{side}.log", os.environ)
            if status:
                sys.exit(f"{side} does not build:\n{text[-3000:]}")

        with open(options.results / "metrics.tsv", "w") as metrics:
            print("scenario", "backend", "repeat", "seconds", "built", "result", sep="\t", file=metrics)
            for name in chosen:
                for repeat in range(options.repeat):
                    salt = str(time.time_ns())[-13:]
                    for side in SIDES if repeat % 2 == 0 else reversed(SIDES):
                        before = (work[side] / LEAF).read_text()
                        SCENARIOS[name](work[side], salt)
                        elapsed, status, built, text = build(side, work[side], logs / f"{name}-{side}-{repeat}.log")
                        if name == "type-error":
                            passed = status != 0 and f"broken{salt}" in text and "GHC-83865" in text
                            (work[side] / LEAF).write_text(before)
                        else:
                            passed = status == 0 and (built == 0) == (name == "no-op")
                        failed = failed or not passed
                        times.setdefault((name, side), []).append(elapsed)
                        result = "ok" if passed else "FAILED"
                        print(name, side, repeat, f"{elapsed:.2f}", built, result, sep="\t", file=metrics, flush=True)
                        print(f"{name:16}{side:12}{elapsed:7.2f}s, built {built:2}, {result}", flush=True)

    print("\n| Scenario | penance | haskell.nix |\n|---|---:|---:|")
    for name in chosen:
        print("| " + " | ".join([name] + [f"{statistics.median(times[name, side]):.2f}s" for side in SIDES]) + " |")
    sys.exit(failed)


if __name__ == "__main__":
    main()
