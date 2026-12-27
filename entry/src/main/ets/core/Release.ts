import { Transport } from './Site';

export const VERSION = '0.0.1';
export const PROJECT = 'https://github.com/hicocos/Audnext-HarmonyOS';

interface GithubRelease {
  tag_name: string;
  draft: boolean;
  prerelease: boolean;
}

export function newer(tag: string, current: string = VERSION): boolean {
  if (!/^v?\d{1,8}\.\d{1,8}\.\d{1,8}$/.test(tag)) return false;
  const parts = tag.replace(/^v/, '').split('.');
  const local = current.split('.');
  for (let i = 0; i < 3; i++) {
    const diff = Number(parts[i]) - Number(local[i]);
    if (diff !== 0) return diff > 0;
  }
  return false;
}

// Deliberately use the raw transport, with no standing connection to a reader's site.
export async function checkRelease(transport: Transport): Promise<string> {
  const data = await transport.send({
    url: 'https://api.github.com/repos/hicocos/Audnext-HarmonyOS/releases/latest',
    method: 'GET', headers: { 'Accept': 'application/vnd.github+json', 'User-Agent': 'Audnext-HarmonyOS/' + VERSION },
    maxBytes: 512 * 1024
  });
  if (data.status !== 200) throw new Error('暂时无法读取 GitHub 发布信息');
  const release = JSON.parse(transport.decode(data.data)) as GithubRelease;
  if (typeof release.tag_name !== 'string' || release.draft !== false || release.prerelease !== false) {
    throw new Error('暂时无法确认最新版本');
  }
  return newer(release.tag_name) ? release.tag_name : '';
}
