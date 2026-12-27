import { fileIo as fs, hash, statfs } from '@kit.CoreFileKit';
import { connection } from '@kit.NetworkKit';
import { Disk } from '../core/Downloads';

export function unmetered(): boolean {
  try {
    return connection.hasDefaultNetSync() && !connection.isDefaultNetMeteredSync();
  } catch {
    return false;
  }
}

export function networkLabel(): string {
  try {
    if (!connection.hasDefaultNetSync()) return '当前未联网';
    const info = connection.getNetCapabilitiesSync(connection.getDefaultNetSync());
    if (info.bearerTypes.includes(connection.NetBearType.BEARER_WIFI)) return '当前使用 Wi-Fi';
    if (info.bearerTypes.includes(connection.NetBearType.BEARER_ETHERNET)) return '当前使用有线网络';
    if (info.bearerTypes.includes(connection.NetBearType.BEARER_CELLULAR)) return '当前使用移动流量';
  } catch {}
  return '已连接网络';
}

export function networkType(): 'offline' | 'metered' | 'wifi' {
  try {
    if (!connection.hasDefaultNetSync()) return 'offline';
    const info = connection.getNetCapabilitiesSync(connection.getDefaultNetSync());
    if (info.bearerTypes.includes(connection.NetBearType.BEARER_WIFI)) return 'wifi';
    return 'metered';
  } catch {
    // No positive Wi-Fi signal. Keep Wi-Fi-only transfers queued.
    return 'metered';
  }
}

export class AudioFiles implements Disk {
  private directory: string;

  constructor(files: string) {
    this.directory = files + '/offline';
  }

  private path(key: string): string {
    if (!/^[a-f0-9]{64}$/.test(key)) throw new Error('本机音频编号无效');
    return this.directory + '/' + key;
  }

  async open(key: string): Promise<fs.File> {
    return fs.open(this.path(key), fs.OpenMode.READ_ONLY);
  }

  async bytes(key: string): Promise<number> {
    const path = this.path(key);
    if (!(await fs.access(path))) return 0;
    return (await fs.stat(path)).size;
  }

  async append(key: string, position: number, data: ArrayBuffer): Promise<void> {
    if (!(await fs.access(this.directory))) await fs.mkdir(this.directory, true);
    const mode = fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | (position ? fs.OpenMode.APPEND : fs.OpenMode.TRUNC);
    const file = await fs.open(this.path(key), mode);
    try {
      if ((await fs.stat(file.fd)).size !== position) throw new Error('本机文件长度已变化，请重试');
      let written = 0;
      while (written < data.byteLength) {
        const n = await fs.write(file.fd, written ? data.slice(written) : data);
        if (n < 1) throw new Error('写入音频失败，请检查本机存储空间');
        written += n;
      }
      await fs.fdatasync(file.fd);
    } finally {
      await fs.close(file);
    }
  }

  async remove(key: string): Promise<void> {
    const path = this.path(key);
    if (await fs.access(path)) await fs.unlink(path);
  }

  async digest(key: string): Promise<string> {
    return hash.hash(this.path(key), 'sha256');
  }

  async free(): Promise<number> {
    if (!(await fs.access(this.directory))) await fs.mkdir(this.directory, true);
    return statfs.getFreeSize(this.directory);
  }
}
