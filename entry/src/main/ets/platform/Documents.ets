import { parseSubtitles, TimedText } from '../core/TimedText';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { utf8 } from './Network';

export async function exportText(context: common.UIAbilityContext, filename: string, value: string,
  active: () => boolean): Promise<boolean> {
  return exportFile(context, filename, utf8(value).buffer as ArrayBuffer, active);
}

export async function exportFile(context: common.UIAbilityContext, filename: string, data: ArrayBuffer,
  active: () => boolean): Promise<boolean> {
  const locations = await new picker.DocumentViewPicker(context).save({ newFileNames: [filename] });
  if (!locations.length || !active()) return false;
  const file = await fs.open(locations[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    let at = 0;
    let complete = false;
    try {
      while (at < data.byteLength) {
        if (!active()) return false;
        const length = await fs.write(file.fd, data.slice(at, at + 262144));
        if (!length) throw new Error('写入未完成，请检查存储空间');
        at += length;
      }
      complete = active();
      return complete;
    } finally {
      if (!complete) await fs.truncate(file.fd, 0).catch(() => {});
    }
  } finally {
    await fs.close(file);
  }
}

export interface DocumentText {
  name: string;
  text: string;
}

function decodeText(bytes: Uint8Array): string {
  if (bytes[0] === 0xFF && bytes[1] === 0xFE) return util.TextDecoder.create('utf-16le').decodeToString(bytes);
  if (bytes[0] === 0xFE && bytes[1] === 0xFF) return util.TextDecoder.create('utf-16be').decodeToString(bytes);
  try {
    return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
  } catch {
    return util.TextDecoder.create('gb18030').decodeToString(bytes);
  }
}

export async function openTimedText(context: common.UIAbilityContext): Promise<DocumentText | undefined> {
  const files = await new picker.DocumentViewPicker(context).select({
    fileSuffixFilters: ['字幕文件|.srt,.vtt,.lrc,.txt'], maxSelectNumber: 1
  });
  if (!files.length) return undefined;
  const path = files[0];
  const file = await fs.open(path, fs.OpenMode.READ_ONLY);
  try {
    const size = (await fs.stat(file.fd)).size;
    if (!Number.isInteger(size) || size < 1 || size > 4194304) throw new Error('请选择不超过 4 MB 的有效字幕文件');
    const data = new Uint8Array(size);
    let at = 0;
    const buffer = new ArrayBuffer(Math.min(size, 262144));
    while (at < size) {
      const n = await fs.read(file.fd, buffer, { length: Math.min(buffer.byteLength, size - at) });
      if (n < 1) throw new Error('未能读取完整字幕');
      data.set(new Uint8Array(buffer, 0, n), at);
      at += n;
    }
    return { name: decodeURIComponent(path.split('/').pop() ?? '字幕').slice(0, 160), text: decodeText(data) };
  } finally {
    await fs.close(file);
  }
}

@Concurrent
export function parseDocument(text: string, name: string, duration: number, offset: number): TimedText {
  return parseSubtitles(text, name, duration, offset);
}
