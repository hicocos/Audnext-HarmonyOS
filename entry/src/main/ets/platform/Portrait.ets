import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { deviceInfo } from '@kit.BasicServicesKit';
import { Frame } from '../core/Portrait';

export interface Picture {
  pixels: image.PixelMap;
  width: number;
  height: number;
}

async function upright(map: image.PixelMap, value: string): Promise<void> {
  const orientation = value.toLowerCase().trim();
  if (['2', 'top-right', '4', 'bottom-left', '5', 'left-top', '7', 'right-bottom'].includes(orientation)) {
    await map.flip(true, false);
  }
  if (['3', 'bottom-right', '4', 'bottom-left'].includes(orientation)) await map.rotate(180);
  if (['6', 'right-top', '7', 'right-bottom'].includes(orientation)) await map.rotate(90);
  if (['5', 'left-top', '8', 'left-bottom'].includes(orientation)) await map.rotate(270);
}

// Only the selected URI is read. No photo library permission, file copies or paths in preferences.
export async function pickPicture(): Promise<Picture | undefined> {
  const picker = new photoAccessHelper.PhotoViewPicker();
  const result = await picker.select({
    MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1
  });
  const uri = result.photoUris[0];
  if (!uri) return undefined;
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
  try {
    const source = image.createImageSource(file.fd);
    try {
      const info = await source.getImageInfo(0);
      const width = info.size.width;
      const height = info.size.height;
      if (width < 1 || height < 1 || width * height > 150000000) throw new Error('请改用较小的图片');
      const scale = Math.min(1, 1200 / Math.max(width, height));
      const pixels = await source.createPixelMap({ editable: true,
        desiredSize: { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) }
      });
      const value = await source.getImageProperty(image.PropertyKey.ORIENTATION).catch(() => '');
      await upright(pixels, value);
      const size = (await pixels.getImageInfo()).size;
      return { pixels, width: size.width, height: size.height };
    } finally {
      await source.release();
    }
  } finally {
    await fs.close(file);
  }
}

export async function cropAvatar(picture: Picture, frame: Frame): Promise<ArrayBuffer> {
  const pixels = image.createPixelMapSync({ size: { width: 256, height: 256 }, editable: true,
    pixelFormat: image.PixelMapFormat.RGBA_8888 });
  const packer = image.createImagePacker();
  try {
    const canvas = new drawing.Canvas(pixels);
    canvas.drawColor(255, 255, 255, 255);
    canvas.drawImageRectWithSrc(picture.pixels, {
      left: frame.left, top: frame.top, right: frame.left + frame.edge, bottom: frame.top + frame.edge
    }, { left: 0, top: 0, right: 256, bottom: 256 },
      new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
    for (const quality of [92, 85, 75, 63]) {
      const options: image.PackingOption = { format: 'image/jpeg', quality };
      const jpeg = deviceInfo.sdkApiVersion >= 13 ? await packer.packToData(pixels, options) :
        await packer.packing(pixels, options);
      if (jpeg.byteLength <= 128 * 1024) return jpeg;
    }
    throw new Error('无法生成合适大小的头像，请更换图片');
  } finally {
    await packer.release();
    await pixels.release();
  }
}
