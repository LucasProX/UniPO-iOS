"""Check the pixels of one fresh iPhone screenshot export, before adding metadata.

These checks catch broken, empty and repeated captures. The XCUITests still own
the scene/label assertions. Pixel statistics cannot prove what a page says.
"""
import argparse
from pathlib import Path
import struct
import zlib

if __package__:
    from .export_guest_screenshots import SAMPLE_SCREENS, SCREENS, checked_image
else:
    from export_guest_screenshots import SAMPLE_SCREENS, SCREENS, checked_image


def _pillow():
    try:
        from PIL import Image, ImageChops, ImageStat
    except (ImportError, OSError) as exc:
        raise ValueError("Pillow is required for iOS screenshot checks. "
                         "Install it in this Python environment with python3 -m pip install Pillow.") from exc
    return Image, ImageChops, ImageStat


def _body(path, image, campus):
    # Bound the input before asking the decoder to allocate the pixel buffer.
    with path.open("rb") as stream:
        stream.seek(16)
        width, height = struct.unpack(">II", stream.read(8))
    if (width < 320 or height < 568 or width * height > 12_000_000
            or not 1.55 <= height / width <= 2.6):
        raise ValueError(f"Unexpected portrait iPhone dimensions {width}x{height}")

    # verify() checks the PNG chunks (including CRCs). It does not decode the
    # pixels, and requires reopening the file before load().
    with image.open(path, formats=["PNG"]) as source:
        if source.n_frames != 1:
            raise ValueError("Expected a single PNG frame")
        source.verify()
    with image.open(path, formats=["PNG"]) as source:
        source.load()
        # Ignore the clock and home indicator. Every populated campus sample
        # should also have content between its shared header and bottom dock.
        # Guest pages can be sparse, with useful controls near the top.
        top, bottom = (0.17, 0.86) if campus else (0.08, 0.94)
        region = source.crop((0, round(height * top), width, round(height * bottom)))
        rgba = region.convert("RGBA")
        alpha = rgba.getchannel("A")
        if sum(alpha.histogram()[:240]) > region.width * region.height * 0.1:
            raise ValueError("Screenshot is largely transparent")
        rgb = image.new("RGB", region.size, "white")
        rgb.paste(rgba, mask=alpha)
        # Compare at the same point scale on 2x and 3x phones. Do not retain a
        # full resolution bitmap per scene while checking the rest of the set.
        thumb = rgb.resize((320, round(rgb.height * 320 / width)),
                           resample=getattr(image, "Resampling", image).BOX)
        return (width, height), thumb


def _changed_pixels(a, b, chops, threshold):
    # Use the strongest channel to keep saturated icons on dark backgrounds.
    red, green, blue = chops.difference(a, b).split()
    return sum(chops.lighter(red, chops.lighter(green, blue)).histogram()[threshold:])


def _check_detail(body, chops):
    # Measure local edges instead of requiring a colorful or busy screen. Even
    # a few words on the sparse guest login prompt have many distinct edges.
    width, height = body.size
    horizontal = _changed_pixels(body.crop((1, 0, width, height)),
                                 body.crop((0, 0, width - 1, height)), chops, 22)
    vertical = _changed_pixels(body.crop((0, 1, width, height)),
                               body.crop((0, 0, width, height - 1)), chops, 22)
    if horizontal + vertical < width * height * 0.0006:
        raise ValueError("Blank or nearly blank screenshot")


def validate_screens(folder: Path, *, campus: bool) -> None:
    """Raise ValueError for an invalid seven-guest or nine-campus PNG export."""
    image, chops, stats = _pillow()
    allowed = SAMPLE_SCREENS if campus else SCREENS
    names = [name for _, name in allowed.values()]
    try:
        if folder.is_symlink() or not folder.is_dir() or {p.name for p in folder.iterdir()} != set(names):
            raise ValueError("Unexpected screenshot directory contents. Check the PNG set before adding metadata.")
    except OSError as exc:
        raise ValueError("Unable to read screenshot directory") from exc

    size = None
    bodies = {}
    for name in names:
        try:
            dimensions, body = _body(checked_image(folder, name), image, campus)
            if size is not None and dimensions != size:
                raise ValueError(f"Inconsistent screen size {dimensions}, expected {size}")
            size = dimensions
            _check_detail(body, chops)
            for other, previous in bodies.items():
                # Ignore tiny changes such as a blinking cursor, minor noise,
                # PNG metadata or just a different compression level.
                if _changed_pixels(body, previous, chops, 14) < body.width * body.height * 0.0008:
                    raise ValueError(f"Repeated scene, indistinguishable from {other}")
            bodies[name] = body
        except (OSError, EOFError, SyntaxError, ValueError, IndexError, OverflowError,
                struct.error, zlib.error, image.DecompressionBombError) as exc:
            raise ValueError(f"{name} failed screenshot validation. {exc}") from exc

    if campus:
        light = bodies[SAMPLE_SCREENS["UniPOSample01Feed"][1]]
        dark = bodies[SAMPLE_SCREENS["UniPOSample08DarkFeed"][1]]
        day = stats.Stat(light.convert("L")).median[0]
        night = stats.Stat(dark.convert("L")).median[0]
        if day < 150 or night > 115 or day - night < 60:
            raise ValueError(f"Expected light and dark feed backgrounds. Median brightness was {day} and {night}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--campus", action="store_true", help="Check nine campus samples instead of seven guest screens")
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    try:
        validate_screens(args.folder, campus=args.campus)
    except ValueError as error:
        parser.exit(1, f"Screenshot validation failed. {error}\n")
    print(f"Validated {len(SAMPLE_SCREENS if args.campus else SCREENS)} iPhone screenshots.")
