#!/usr/bin/env python3
"""Prepare SilentKey's 20-clip benchmark from an authorised local LRS3 copy.

Use Python 3.10+ with NumPy and PyArrow. The script reads a local file only.
Tested with Python 3.12, NumPy 2.3.5 and PyArrow 26.0.1.

    python3 -m pip install numpy pyarrow
    python3 Tools/prepare_clips.py /path/to/first.parquet /tmp/silentkey-eval

Expected source in the mattymchen/lrs3-test dataset, default/train split
    https://huggingface.co/datasets/mattymchen/lrs3-test/tree/9c28ed4b7c87b720f030b5996ef6e7789d7f4a8a/data
    train-00000-of-00002-6d235766a16b101a.parquet

Rows 0 to 19 contain pre-aligned 96 x 96 greyscale mouth crops at 25 fps.
The script discards four pixels on each side. It preserves frame order and
writes raw, headerless uint8 arrays in time, row, column order. Each paired
UTF-8 transcript has outer whitespace stripped and one final line feed.
Keep the resulting data outside the source tree and observe the dataset terms.
"""

import argparse
import hashlib
from pathlib import Path


COUNT = 20
# SHA-256 of each set of files concatenated in ascending, two-digit index order.
EXPECTED = {
    "bin": "613ed9d34c494c45999492efc5b26786b060e5f7d9415194afee14f84b047b8e",
    "txt": "0fd9c8550f20c172a3ef98859a0e694ca19dcefa1ea15461fb0a0ae59a293e56",
}


def extract(shard):
    import numpy as np
    import pyarrow.parquet as pq

    source = pq.ParquetFile(shard)
    columns = ["idx", "video", "label"]
    rows = next(source.iter_batches(batch_size=COUNT, columns=columns), None)
    if rows is None or rows["idx"].to_pylist() != list(range(COUNT)):
        raise ValueError("Expected indices 0 through 19 in the first shard")

    files = {}
    for i in range(COUNT):
        frames = rows["video"][i].values
        lines = frames.flatten()
        pixels = lines.flatten().to_numpy()
        if (not len(frames) or pixels.dtype != np.uint8
                or not np.all(frames.value_lengths().to_numpy() == 96)
                or not np.all(lines.value_lengths().to_numpy() == 96)):
            raise ValueError(f"Row {i} must contain 96 x 96 greyscale uint8 frames")
        video = pixels.reshape(len(frames), 96, 96)
        files[f"{i:02d}.bin"] = video[:, 4:92, 4:92].tobytes(order="C")
        label = rows["label"][i].as_py().strip()
        files[f"{i:02d}.txt"] = (label + "\n").encode("utf-8")

    for suffix, expected in EXPECTED.items():
        digest = hashlib.sha256()
        for i in range(COUNT):
            digest.update(files[f"{i:02d}.{suffix}"])
        if digest.hexdigest() != expected:
            raise ValueError(f"The .{suffix} files differ from the benchmark. Check the dataset revision.")
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("shard", type=Path, help="First local Parquet shard")
    parser.add_argument("output", type=Path, help="New directory for the 20 .bin and .txt pairs")
    args = parser.parse_args()
    if not args.shard.is_file():
        parser.error("Provide the path to the first Parquet shard")
    if args.output.exists():
        parser.error("Choose a new output directory to avoid mixing benchmark runs")
    try:
        files = extract(args.shard)
        args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
        for name, contents in files.items():
            with (args.output / name).open("xb") as target:
                target.write(contents)
    except ImportError:
        parser.error("Install the dependencies with python3 -m pip install numpy pyarrow")
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
        parser.error(str(exc))
    print(f"Verified and wrote {COUNT} clip and transcript pairs in {args.output}")
    for suffix, checksum in EXPECTED.items():
        print(f"SHA-256 for concatenated .{suffix} files  {checksum}")


if __name__ == "__main__":
    main()
