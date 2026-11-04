// 密钥句柄（平台无关）。设备实现内部可换算成 cryptoFramework.SymKey。

export class SymKey {
  readonly alg: string; // 'AES' | 'HMAC'
  readonly data: Uint8Array;

  constructor(alg: string, data: Uint8Array) {
    this.alg = alg;
    this.data = data;
  }

  zero(): void {
    this.data.fill(0);
  }
}
