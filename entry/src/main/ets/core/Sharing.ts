import { Timeline } from './Models';
import { originOf, safeId } from './Site';

export interface BookLink {
  origin: string;
  item: string;
  at?: number;
  version?: string;
}

export function bookAddress(value: BookLink): string {
  const address = originOf(value.origin, true) + '/app/#/reader/book/' + safeId(value.item);
  if (value.at === undefined || !value.version) return address;
  if (!Number.isSafeInteger(value.at) || value.at < 0) throw new Error('无效的分享位置');
  return address + '?at_ms=' + value.at + '&version=' + safeId(value.version);
}

const ID = '[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}';
const fragment = new RegExp('^/reader/book/(' + ID + ')(?:\\?at_ms=([0-9]{1,16})&version=(' + ID + '))?$');

export function parseBookLink(input: string): BookLink | undefined {
  if (!input || input.length > 3000) return undefined;
  const lines = input.trim().split(/\r?\n/).map(v => v.trim()).filter(line => /^https?:\/\//i.test(line));
  if (lines.length !== 1) return undefined;
  const match = /^(https:\/\/[^/?#\s]+)(?:\/app)?\/?#(.+)$/.exec(lines[0]);
  if (!match) return undefined;
  const fields = fragment.exec(match[2]);
  if (!fields) return undefined;
  const at = fields[2] === undefined ? undefined : Number(fields[2]);
  if (at !== undefined && !Number.isSafeInteger(at)) return undefined;
  try {
    const origin = originOf(match[1], true);
    return { origin, item: fields[1].toLowerCase(), at, version: fields[3]?.toLowerCase() };
  } catch {
    return undefined;
  }
}

export function sharedPosition(link: BookLink, timeline?: Timeline): number | undefined {
  if (!timeline || link.at === undefined || timeline.media_version_id !== link.version || link.at > timeline.duration_ms) {
    return undefined;
  }
  return link.at;
}
