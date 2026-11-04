// UUID v4（小写）。对齐 Android UUID.randomUUID() 的用途：entry/group/slot id。
// 随机源注入，便于测试与平台适配（设备侧用 cryptoFramework.createRandom）。

export type RandomSource = (len: number) => Uint8Array;

export function uuidV4(rand: RandomSource): string {
  const b = rand(16);
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // variant
  const hex: string[] = [];
  for (let i = 0; i < 16; i++) {
    const v = b[i] & 0xff;
    hex.push((v >> 4).toString(16));
    hex.push((v & 0xf).toString(16));
  }
  return hex.slice(0, 8).join('') + '-' + hex.slice(8, 12).join('') + '-' + hex.slice(12, 16).join('')
    + '-' + hex.slice(16, 20).join('') + '-' + hex.slice(20, 32).join('');
}

const UUID_RE = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;

export function isValidUuid(s: string): boolean {
  return UUID_RE.test(s);
}
