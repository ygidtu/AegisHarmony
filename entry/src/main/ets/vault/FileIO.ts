// 文件选择 / 读写（导入导出入口）。
// 依赖 @kit.CoreFileKit：DocumentViewPicker（选择/保存）与 fileIo（读写）。
// 读取：DocumentViewPicker.select -> uri -> openSync(READ_ONLY) -> readSync 循环 -> utf8Decode
// 写入：DocumentViewPicker.save   -> uri -> openSync(WRITE_ONLY|CREATE|TRUNC) -> writeSync 循环 -> close
//
// 注意：Aegis 保持离线属性，备份文件完全由用户通过系统文件选择器读写，不外传。

import { picker } from '@kit.CoreFileKit';
import { fileIo } from '@kit.CoreFileKit';
import { utf8Encode, utf8Decode } from '../core/index';

const CHUNK = 64 * 1024;

function readAll(uri: string): string {
  const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
  try {
    // 分块读取直到 EOF（不依赖 fstat；部分上下文中不可用）
    const chunks: Uint8Array[] = [];
    let total = 0;
    for (;;) {
      const buf = new ArrayBuffer(CHUNK);
      const n = fileIo.readSync(file.fd, buf);
      if (n <= 0) {
        break;
      }
      chunks.push(new Uint8Array(buf, 0, n));
      total += n;
    }
    const all = new Uint8Array(total);
    let off = 0;
    for (const c of chunks) {
      all.set(c, off);
      off += c.length;
    }
    return utf8Decode(all);
  } finally {
    fileIo.closeSync(file.fd);
  }
}

function writeAll(uri: string, text: string): void {
  const file = fileIo.openSync(
    uri,
    fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
  );
  try {
    // writeSync 的 buffer 只接受 ArrayBuffer | string；直接写字符串（内部按 UTF-8 编码），
    // 不要传 Uint8Array（会报 13900002 invalid array buffer or options）。
    fileIo.writeSync(file.fd, text);
  } finally {
    fileIo.closeSync(file.fd);
  }
}

/** 选择 .json 备份并读为文本。用户取消时抛出错误，由调用方处理。 */
export async function pickVaultFile(): Promise<string> {
  const dp = new picker.DocumentViewPicker();
  const uris = await dp.select({ maxSelectNumber: 1, fileSuffixFilters: ['.json'] });
  if (uris.length === 0) {
    throw new Error('未选择文件');
  }
  return readAll(uris[0]);
}

/** 通过保存选择器写入文本文件。fileName 为不含路径的文件名，由用户选择目录。 */
export async function saveVaultFile(text: string, fileName: string): Promise<void> {
  const dp = new picker.DocumentViewPicker();
  const uris = await dp.save({ newFileNames: [fileName] });
  if (uris.length === 0) {
    throw new Error('未选择保存位置');
  }
  writeAll(uris[0], text);
}
