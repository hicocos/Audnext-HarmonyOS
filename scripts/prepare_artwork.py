#!/usr/bin/env python3
"""Generate the phone and wide WebP illustrations from Audnext Desktop v0.3 (Pillow)."""
from argparse import ArgumentParser
from pathlib import Path

from PIL import Image, ImageOps

MEDIA = Path(__file__).resolve().parents[1] / 'entry/src/main/resources/base/media'
FILTER = Image.Resampling.LANCZOS


def write(image, name):
    image.save(MEDIA / (name + '.webp'), format='WEBP', method=6, quality=94)


def prepare(source):
    # Match the Android compositions. Leave the diagonal tide and both
    # foreground folds visible at phone aspect ratios.
    for mode in ('Day', 'Night'):
        image = Image.open(source / 'Glass' / (mode + '.jpg'))
        width, height = image.size
        key = 'tide_' + mode.lower()
        write(image.resize((1080, 1920), FILTER, box=(width * .14, 0, width * .86, height)), key)
        write(image.resize((1620, 1080), FILTER), key + '_wide')
    coast = Image.open(source / 'Coast.jpg')
    scene = ImageOps.fit(coast, (1080, 1620), FILTER)
    mask = Image.new('L', scene.size, 255)
    mask.paste(Image.linear_gradient('L').transpose(Image.Transpose.FLIP_TOP_BOTTOM).resize((1080, 220)), (0, 1400))
    portrait = Image.new('RGB', (1080, 2520), '#081e2c')
    portrait.paste(scene, mask=mask)
    write(portrait, 'harbor')
    write(Image.open(source / 'Glass' / 'Harbor.jpg').resize((1620, 1080), FILTER), 'harbor_wide')
    write(coast.resize((600, 756), FILTER), 'cove')
    write(Image.open(source / 'Bay.jpg').resize((1240, 460), FILTER), 'lighthouse')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('assets', type=Path, help='Audnext-Desktop/apps/assets')
    prepare(parser.parse_args().assets)
