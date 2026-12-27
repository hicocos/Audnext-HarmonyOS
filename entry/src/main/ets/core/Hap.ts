import { BUILD_NUMBER, newer, ReleaseInfo } from './Release';

interface App {
  bundleName: string;
  versionName: string;
  versionCode: number;
  buildMode: string;
  debug: boolean;
}

interface ModuleFile {
  app: App;
}

interface Version {
  code: number;
  name: string;
}

interface PackedApp {
  bundleName: string;
  version: Version;
}

interface Summary {
  app: PackedApp;
}

interface PackFile {
  summary: Summary;
}

const INVALID = '更新包格式或版本不匹配，请重新检查更新';

// Read only the two stored JSON manifests of the unsigned release. Do not
// unpack paths, run code, process ZIP64, or grant install permission.
function readPackage(data: ArrayBuffer, decode: (bytes: ArrayBuffer) => string): App {
  const view = new DataView(data);
  const tail = data.byteLength - 22;
  if (tail < 0 || view.getUint32(tail, true) !== 0x06054b50 ||
    view.getUint32(tail + 4, true) !== 0 || view.getUint16(tail + 20, true)) throw new Error(INVALID);
  const count = view.getUint16(tail + 10, true);
  const start = view.getUint32(tail + 16, true);
  if (count !== view.getUint16(tail + 8, true) || count < 3 || count > 4096 ||
    start + view.getUint32(tail + 12, true) !== tail) throw new Error(INVALID);

  let index = start;
  let header = 0;
  let moduleInfo = '';
  let pack = '';
  const names = new Set<string>();
  for (let i = 0; i < count; i++) {
    if (index + 46 > tail || view.getUint32(index, true) !== 0x02014b50 ||
      view.getUint32(index + 42, true) !== header || header + 30 > start ||
      view.getUint32(header, true) !== 0x04034b50) throw new Error(INVALID);
    const flags = view.getUint16(index + 8, true);
    const length = view.getUint16(index + 28, true);
    const size = view.getUint32(index + 20, true);
    const offset = header + 30 + length + view.getUint16(header + 28, true);
    if ((flags & 0xf7ff) !== 0 || flags !== view.getUint16(header + 6, true) ||
      view.getUint16(index + 10, true) || view.getUint16(header + 8, true) ||
      size !== view.getUint32(index + 24, true) || size !== view.getUint32(header + 18, true) ||
      size !== view.getUint32(header + 22, true) || offset + size > start || length > 512 || !length ||
      length !== view.getUint16(header + 26, true) || index + 46 + length > tail) throw new Error(INVALID);
    const name = decode(data.slice(index + 46, index + 46 + length));
    if (!/^[a-zA-Z0-9_.\/-]+$/.test(name) || name.split('/').some(part => !part || part === '..' || part === '.') ||
      name !== decode(data.slice(header + 30, header + 30 + length)) || names.has(name)) throw new Error(INVALID);
    names.add(name);
    if (name === 'module.json' || name === 'pack.info') {
      if (!size || size > 262144) throw new Error(INVALID);
      const json = decode(data.slice(offset, offset + size));
      if (name === 'module.json') moduleInfo = json;
      else pack = json;
    }
    header = offset + size;
    index += 46 + length + view.getUint16(index + 30, true) + view.getUint16(index + 32, true);
  }
  if (index !== tail || header !== start || !names.has('ets/modules.abc')) throw new Error(INVALID);
  const app = (JSON.parse(moduleInfo) as ModuleFile).app;
  const packed = (JSON.parse(pack) as PackFile).summary.app;
  if (app.bundleName !== 'com.audnext.reader' || app.buildMode !== 'release' || app.debug !== false ||
    app.bundleName !== packed.bundleName || app.versionName !== packed.version.name ||
    !Number.isSafeInteger(app.versionCode) || app.versionCode !== packed.version.code) throw new Error(INVALID);
  return app;
}

export function verifyUpdate(release: ReleaseInfo, data: ArrayBuffer, sha256: string,
  decode: (bytes: ArrayBuffer) => string): void {
  if (!release.asset || data.byteLength !== release.asset.size || 'sha256:' + sha256 !== release.asset.digest) {
    throw new Error('更新包 SHA-256 校验失败，未保存文件');
  }
  try {
    const app = readPackage(data, decode);
    if (!newer(release.tag) || app.versionName !== release.tag.replace(/^v/, '') || app.versionCode <= BUILD_NUMBER) {
      throw new Error(INVALID);
    }
  } catch {
    throw new Error(INVALID);
  }
}
