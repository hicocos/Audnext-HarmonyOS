import { BusinessError } from '@kit.BasicServicesKit';
import { cert } from '@kit.DeviceCertificateKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { decode } from './Network';

const BEGIN = '-----BEGIN CERTIFICATE-----';
const END = '-----END CERTIFICATE-----';
const INVALID = '请选择站点管理员提供的有效 X.509 证书（PEM 或 DER），请勿选择私钥';

function derParts(bytes: Uint8Array): Uint8Array[] {
  if (bytes[0] === 0x30) return [bytes];
  const pem = decode(bytes).replace(/^\uFEFF/, '').trim();
  const blocks = pem.split(BEGIN);
  if (blocks[0] || blocks.length < 2 || blocks.length > 65) throw new Error(INVALID);
  const codec = new util.Base64Helper();
  return blocks.slice(1).map((block: string) => {
    const parts = block.split(END);
    if (parts.length !== 2 || parts[1].trim()) throw new Error(INVALID);
    const base64 = parts[0].replace(/\s+/g, '');
    if (!/^[a-zA-Z0-9+/]+={0,2}$/.test(base64) || base64.length % 4) throw new Error(INVALID);
    return codec.decodeSync(base64);
  });
}

// Parse and re-encode only public X.509 objects. No system trust store is changed.
async function bundle(bytes: Uint8Array): Promise<string> {
  const out: string[] = [];
  const codec = new util.Base64Helper();
  const now = new Date().toISOString().slice(2, 19).replace(/\D/g, '') + 'Z';
  try {
    for (const data of derParts(bytes)) {
      const x509 = await cert.createX509Cert({ data, encodingFormat: cert.EncodingFormat.FORMAT_DER });
      x509.checkValidityWithDate(now);
      const encoded = await x509.getEncoded();
      if (encoded.data.length !== data.length || encoded.data.some((v, i) => v !== data[i])) throw new Error(INVALID);
      const base64 = codec.encodeToStringSync(encoded.data);
      out.push(BEGIN);
      for (let i = 0; i < base64.length; i += 64) out.push(base64.slice(i, i + 64));
      out.push(END);
    }
    return out.join('\n') + '\n';
  } catch (e) {
    const error = e as BusinessError;
    if (error.code === 19030003 || error.code === 19030004) throw new Error('证书已过期或尚未生效，请核对证书和系统时间');
    throw new Error(INVALID);
  }
}

export async function importCertificate(context: common.UIAbilityContext): Promise<string | undefined> {
  const locations = await new picker.DocumentViewPicker(context).select({ maxSelectNumber: 1 });
  if (!locations.length) return undefined;
  const file = await fs.open(locations[0], fs.OpenMode.READ_ONLY);
  try {
    const size = (await fs.stat(file.fd)).size;
    if (size < 1 || size > 262144 || !Number.isSafeInteger(size)) throw new Error('请选择 256 KB 以内的证书文件');
    const bytes = new Uint8Array(size);
    const part = new ArrayBuffer(Math.min(size, 65536));
    let at = 0;
    while (at < size) {
      const n = await fs.read(file.fd, part, { length: Math.min(part.byteLength, size - at) });
      if (n <= 0) throw new Error('未读到完整的证书文件');
      bytes.set(new Uint8Array(part, 0, n), at);
      at += n;
    }
    return bundle(bytes);
  } finally {
    await fs.close(file);
  }
}
