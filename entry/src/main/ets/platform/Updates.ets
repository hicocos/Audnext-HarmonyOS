import { statfs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { Cancellation } from '../core/Cancel';
import { fetchUpdate, ReleaseInfo } from '../core/Release';
import { verifyUpdate } from '../core/Hap';
import { HarmonyTransport, hex } from './Network';

export async function downloadUpdate(cache: string, release: ReleaseInfo, signal: Cancellation,
  progress: (received: number) => void): Promise<ArrayBuffer> {
  if (!release.asset) throw new Error('请重新检查更新');
  const free = await statfs.getFreeSize(cache);
  if (free < release.asset.size) throw new Error('设备可用空间不足，请清理缓存后重试');
  const net = new HarmonyTransport();
  const data = await fetchUpdate(net, release, signal, progress);
  const md = cryptoFramework.createMd('SHA256');
  await md.update({ data: new Uint8Array(data) });
  const digest = hex((await md.digest()).data);
  signal.check();
  verifyUpdate(release, data, digest, (bytes: ArrayBuffer) => net.decode(bytes));
  return data;
}
