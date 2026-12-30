#!/usr/bin/env python3
"""Word error rate of SayFeather on your own recordings.

Usage: python3 scripts/wer.py FOLDER [path/to/SayFeather binary]
FOLDER holds pairs such as note1.wav and note1.txt (the words actually spoken).
"""
import pathlib
import re
import subprocess
import sys
import time


def words(text):
    text = text.lower().replace("\u2019", "'")
    return re.sub(r"[^\w' ]+", " ", text).split()


def errors(ref, hyp):
    """Fewest word substitutions, insertions and deletions turning ref into hyp."""
    row = list(range(len(hyp) + 1))
    for i, r in enumerate(ref, 1):
        diag, row[0] = row[0], i
        for j, h in enumerate(hyp, 1):
            diag, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, diag + (r != h))
    return row[-1]


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    folder = pathlib.Path(sys.argv[1])
    app = sys.argv[2] if len(sys.argv) == 3 else "SayFeather.app/Contents/MacOS/SayFeather"
    total_errors = total_words = 0
    total_time = 0.0
    for wav in sorted(folder.glob("*.wav")):
        ref_file = wav.with_suffix(".txt")
        if not ref_file.exists():
            print(f"skipped {wav.name}: no {ref_file.name}")
            continue
        ref = words(ref_file.read_text(encoding="utf-8"))
        start = time.monotonic()
        out = subprocess.run([app, "--transcribe", str(wav)], capture_output=True, text=True, check=True).stdout
        total_time += time.monotonic() - start
        wrong = errors(ref, words(out))
        total_errors += wrong
        total_words += len(ref)
        print(f"{wav.name}: {wrong} errors in {len(ref)} words")
    if not total_words:
        sys.exit("No .wav and .txt pairs found.")
    print(f"WER {100 * total_errors / total_words:.1f}% over {total_words} words, {total_time:.1f} s including model loading")


if __name__ == "__main__":
    main()
