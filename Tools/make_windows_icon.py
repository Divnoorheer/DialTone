#!/usr/bin/env python3
"""Create the Windows icon without modifying the macOS asset catalog."""
from argparse import ArgumentParser
from pathlib import Path
from PIL import Image


def main() -> None:
    parser = ArgumentParser()
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    image = Image.open(args.source).convert("RGBA")
    image.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    image.save(args.output, format="ICO", sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])


if __name__ == "__main__":
    main()
