// M1 核心兼容性 Hypium 测试（设备/模拟器上走 cryptoFramework 路径）。
// 权威向量与 tools/compat_probe/golden_vectors_full.json 一致（Node 侧 58/58 已 PASS），
// 本文件用于证明同一 core 在 HarmonyOS 引擎 + 原生 crypto 上逐位复现。

import { describe, it, expect, TestType, Size, Level } from '@ohos/hypium';
import {
  base32Decode, base32Encode, hexDecode, hexEncode, b64Decode, b64Encode,
  hotp, totp, steam, motp, yandex, pow10Int, formatDecimal,
  parseVaultFile, parseContent, importVault, otpInfoFromJson, toBytesOld, exportableSlots,
  isEncryptedFile, vaultFileToJsonText, contentToJson, encryptVault,
  yandexValidateSecret, SymKey, SlotModel, toHashAlg,
} from '../../../main/ets/core/index';
import { frameworkPrimitives } from '../../../main/ets/core/crypto/framework';
import { ENCRYPTED_VAULT, PLAIN_V1, PLAIN_V2_GROUPED } from './Fixtures';

const RFC_SECRET = new Uint8Array([
  0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x30,
  0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x30]);
const SEED32 = str2bytes('12345678901234567890123456789012');
const SEED64 = str2bytes('1234567890123456789012345678901234567890123456789012345678901234');

function str2bytes(s: string): Uint8Array {
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) {
    out[i] = s.charCodeAt(i) & 0xff;
  }
  return out;
}

function randBytes(len: number): Uint8Array {
  return frameworkPrimitives().generateRandomBytes(len);
}

export default function coreTest() {
  describe('CoreCompatTest', () => {
    // ---------- 编码 ----------
    it('base32_roundtrip', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      expect(base32Encode(base32Decode('AAAQEA777Y'))).assertEqual('AAAQEA777Y');
      expect(hexEncode(base32Decode('JBSWY3DPEHPK3PXP'))).assertEqual('48656c6c6f21deadbeef');
      expect(base32Encode(str2bytes('Hello!'))).assertEqual('JBSWY3DPEE');
      // 容忍空格/横线/小写
      expect(hexEncode(base32Decode('jbsw y3dp-ehpk3pxp'))).assertEqual('48656c6c6f21deadbeef');
    });

    it('hex_base64', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      expect(hexEncode(hexDecode('DeAdBeEf'))).assertEqual('deadbeef');
      expect(b64Encode(str2bytes('aegis'))).assertEqual('YWVnaXM=');
      expect(hexEncode(b64Decode('YWVnaXM='))).assertEqual('6165676973');
    });

    // ---------- HOTP / TOTP (RFC 4226 / 6238) ----------
    it('hotp_rfc4226', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, async () => {
      const prims = frameworkPrimitives();
      const expected = ['755224', '287082', '359152', '969429', '338314',
        '254676', '287922', '162583', '399871', '520489'];
      for (let c = 0; c < 10; c++) {
        const got = await hotp(prims, RFC_SECRET, 'SHA1', 6, c);
        expect(got).assertEqual(expected[c]);
      }
    });

    it('totp_rfc6238', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, async () => {
      const prims = frameworkPrimitives();
      const cases: Array<Array<Object>> = [
        [59, 'SHA1', RFC_SECRET, '94287082'],
        [59, 'SHA256', SEED32, '46119246'],
        [59, 'SHA512', SEED64, '90693936'],
        [1111111109, 'SHA1', RFC_SECRET, '07081804'],
        [1111111111, 'SHA1', RFC_SECRET, '14050471'],
        [2000000000, 'SHA512', SEED64, '38618901'],
        [20000000000, 'SHA1', RFC_SECRET, '65353130'],
      ];
      for (const c of cases) {
        const got = await totp(prims, c[2] as Uint8Array, toHashAlg(c[1] as string), 8, 30, c[0] as number);
        expect(got).assertEqual(c[3] as string);
      }
    });

    it('steam_code', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, async () => {
      const prims = frameworkPrimitives();
      const got = await steam(prims, base32Decode('JBSWY3DPEHPK3PXP'), 'SHA1', 5, 30, 1641559648);
      expect(got).assertEqual('DWNDW');
    });

    it('motp_android_vectors', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, async () => {
      const prims = frameworkPrimitives();
      const vectors: Array<Array<Object>> = [
        [165892298, '1234', 'e3152afee62599c8', 'e7d8b6'],
        [123456789, '1234', 'e3152afee62599c8', '4ebfb2'],
        [1659540020, '9999', 'bbb1912bb5c515be', 'ced7b1'],
        [1659539878, '9999', 'bbb1912bb5c515be', '1a14f8'],
      ];
      for (const v of vectors) {
        const got = await motp(prims, hexDecode(v[2] as string), 6, 10, v[1] as string, v[0] as number);
        expect(got).assertEqual(v[3] as string);
      }
    });

    it('yandex_android_vectors', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, async () => {
      const prims = frameworkPrimitives();
      const vectors: Array<Array<Object>> = [
        ['5239', '6SB2IKNM6OBZPAVBVTOHDKS4FAAAAAAADFUTQMBTRY', 1641559648, 'umozdicq'],
        ['7586', 'LA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI', 1581064020, 'oactmacq'],
        ['7586', 'LA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI', 1581090810, 'wemdwrix'],
        ['5210481216086702', 'JBGSAU4G7IEZG6OY4UAXX62JU4AAAAAAHTSG4HXU3M', 1581091469, 'dfrpywob'],
        ['5210481216086702', 'JBGSAU4G7IEZG6OY4UAXX62JU4AAAAAAHTSG4HXU3M', 1581093059, 'vunyprpd'],
      ];
      for (const v of vectors) {
        const got = await yandex(prims, base32Decode(v[1] as string), v[0] as string, 8, 30, v[2] as number);
        expect(got).assertEqual(v[3] as string);
      }
    });

    it('yandex_secret_validation', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      // Android YandexInfoTest：正确 26B、QR 16B 免校验、CRC 失败、长度非法
      yandexValidateSecret(base32Decode('LA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI'));
      yandexValidateSecret(base32Decode('LA2V6KMCGYMWWVEW64RNP3JA3I'));
      let threw1 = false;
      try {
        yandexValidateSecret(base32Decode('AA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI'));
      } catch (e) {
        threw1 = true;
      }
      expect(threw1).assertTrue();
      let threw2 = false;
      try {
        yandexValidateSecret(base32Decode('AA2V6KMCGJA3IAAAAAAHTSG4HRZPI'));
      } catch (e) {
        threw2 = true;
      }
      expect(threw2).assertTrue();
    });

    // ---------- scrypt ----------
    it('scrypt_rfc7914', TestType.FUNCTION | Size.MEDIUMTEST | Level.LEVEL1, async () => {
      const prims = frameworkPrimitives();
      const got1 = hexEncode(await prims.scrypt(str2bytes(''), str2bytes(''), 16, 1, 1, 64));
      expect(got1).assertEqual('77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906');
      const got2 = hexEncode(await prims.scrypt(str2bytes('password'), str2bytes('NaCl'), 1024, 8, 16, 64));
      expect(got2).assertEqual('fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b3731622eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640');
    });

    // ---------- 真实 fixture 解密 ----------
    it('import_encrypted_fixture', TestType.FUNCTION | Size.LARGETEST | Level.LEVEL0, async () => {
      const prims = frameworkPrimitives();
      const outcome = await importVault(prims, ENCRYPTED_VAULT, 'test', randBytes);
      expect(outcome.content.entries.length).assertEqual(7);
      expect(outcome.content.sourceVersion).assertEqual(1);
      expect(outcome.content.version).assertEqual(3);
      // 顺序保持：Android fixture 前 3 条 totp、接 3 条 hotp、最后 1 条 steam
      expect(outcome.content.entries[0].type).assertEqual('totp');
      expect(outcome.content.entries[3].type).assertEqual('hotp');
      expect(outcome.content.entries[6].type).assertEqual('steam');
      // UUID 保留
      expect(outcome.content.entries[0].uuid).assertEqual('3ed86fe8-c674-493c-9843-1e5c1145f702');
      // 端到端 OTP（固定时间戳）
      const pr = prims;
      const c0 = await totp(pr, outcome.content.entries[0].info.secret,
        toHashAlg(outcome.content.entries[0].info.algo as string),
        outcome.content.entries[0].info.digits,
        outcome.content.entries[0].info.period, 1641559648);
      expect(c0.length).assertEqual(6);
      const c6 = await steam(pr, outcome.content.entries[6].info.secret, 'SHA1', 5, 30, 1641559648);
      expect(c6.length).assertEqual(5);
    });

    it('wrong_password_fails', TestType.FUNCTION | Size.MEDIUMTEST | Level.LEVEL1, async () => {
      const prims = frameworkPrimitives();
      let failed = false;
      try {
        await importVault(prims, ENCRYPTED_VAULT, 'wrong-password', randBytes);
      } catch (e) {
        failed = true;
      }
      expect(failed).assertTrue();
    });

    // ---------- 明文 v1 默认值 ----------
    it('plain_v1_defaults', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      const f = parseVaultFile(PLAIN_V1, randBytes);
      const c = parseContent(f.dbPlain as Record<string, Object | null>, randBytes).content;
      expect(c.entries.length).assertEqual(7);
      expect(c.entries[0].note).assertEqual('');
      expect(c.entries[0].favorite).assertEqual(false);
      expect(c.sourceVersion).assertEqual(1);
    });

    // ---------- v2 旧 group 迁移 ----------
    it('v2_group_migration', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      const f = parseVaultFile(PLAIN_V2_GROUPED, randBytes);
      const r = parseContent(f.dbPlain as Record<string, Object | null>, randBytes);
      expect(r.groupsMigrationFresh).assertTrue();
      expect(r.content.groups.length).assertEqual(2); // group1 / group2（名称去重）
      // 条目里不应再有 sentinel，全部引用真实 UUID
      for (const e of r.content.entries) {
        for (const g of e.groups) {
          expect(g.startsWith('\u0000')).assertFalse();
        }
      }
    });

    // ---------- OtpInfo 兼容行为 ----------
    it('md5_correction_and_fixed_params', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      const totpInfo = otpInfoFromJson('totp', {
        'secret': 'JBSWY3DPEHPK3PXP', 'algo': 'MD5', 'digits': 6, 'period': 30,
      } as Record<string, Object | null>);
      expect(totpInfo.algo).assertEqual('SHA1'); // 非 motp 的 MD5 -> SHA1
      const motpInfo = otpInfoFromJson('motp', {
        'secret': 'JBSWY3DPEHPK3PXP', 'algo': 'MD5', 'digits': 6, 'pin': '1234',
      } as Record<string, Object | null>);
      expect(motpInfo.algo).assertEqual('MD5'); // motp 保留 MD5
      expect(motpInfo.period).assertEqual(10);
      const yinfo = otpInfoFromJson('yandex', {
        'secret': 'LA2V6KMCGYMWWVEW64RNP3JA3I', 'algo': 'SHA256', 'digits': 8, 'pin': '7586',
      } as Record<string, Object | null>);
      expect(yinfo.digits).assertEqual(8);
      expect(yinfo.period).assertEqual(30);
    });

    it('digits_10_overflow_repro', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      // Java: (int)Math.pow(10,10) == 1410065408（溢出）。formatDecimal 必须逐位复刻。
      expect(pow10Int(10)).assertEqual(1410065408);
      expect(formatDecimal(2147483647, 10)).assertEqual(String(2147483647 % 1410065408).padStart(10, '0'));
    });

    // ---------- exportable 剥离规则 ----------
    it('exportable_slots_strip', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      const mk = (type: number, uuid: string, isBackup: boolean): SlotModel => {
        const s: SlotModel = { type, uuid, key: '', keyParams: { nonce: '', tag: '' }, n: 1, r: 1, p: 1, salt: '', repaired: true, isBackup };
        return s;
      };
      const out = exportableSlots([mk(1, 'a', false), mk(1, 'b', true), mk(2, 'c', false), mk(0, 'd', false)]);
      const uuids: string[] = [];
      for (const s of out) uuids.push(s.uuid);
      expect(uuids).assertDeepEquals(['b', 'd']); // 剥离 biometric 与普通密码槽（存在 backup 时），保留 raw
      const out2 = exportableSlots([mk(1, 'a', false), mk(2, 'c', false)]);
      const uuids2: string[] = [];
      for (const s of out2) uuids2.push(s.uuid);
      expect(uuids2).assertDeepEquals(['a']); // 无 backup 槽时保留普通密码槽
    });

    // ---------- 旧密码编码 fallback ----------
    it('toBytesOld_semantics', TestType.FUNCTION | Size.SMALLTEST | Level.LEVEL0, () => {
      const old = toBytesOld('p\u00e9ss'); // JS 长度 4 -> capacity 12
      expect(old.length).assertEqual(12);
      expect(old[11]).assertEqual(0);
    });

    // ---------- 导出往返：明文（验证鸿蒙导出可被自身/Android 重新解析）----------
    it('export_plain_roundtrip', TestType.FUNCTION | Size.MEDIUMTEST | Level.LEVEL1, () => {
      const f = parseVaultFile(PLAIN_V1, randBytes);
      const c = parseContent(f.dbPlain as Record<string, Object | null>, randBytes).content;
      const json = vaultFileToJsonText({ content: c, headerSlots: null, headerParams: null, db: null });
      // 顶层结构对齐 Android 明文导出：version=1，header.slots=null，db 为 content 对象
      const obj = JSON.parse(json) as Record<string, Object | null>;
      expect(obj['version']).assertEqual(1);
      const header = obj['header'] as Record<string, Object | null>;
      expect(header['slots']).assertNull();
      expect(header['params']).assertNull();
      const db = obj['db'] as Record<string, Object | null>;
      expect(db['version']).assertEqual(3);
      // 重新解析
      const f2 = parseVaultFile(json, randBytes);
      expect(isEncryptedFile(f2)).assertFalse();
      const c2 = parseContent(f2.dbPlain as Record<string, Object | null>, randBytes).content;
      expect(c2.entries.length).assertEqual(c.entries.length);
      expect(c2.groups.length).assertEqual(c.groups.length);
      for (let i = 0; i < c.entries.length; i++) {
        const a = c.entries[i];
        const b = c2.entries[i];
        expect(b.uuid).assertEqual(a.uuid);
        expect(b.name).assertEqual(a.name);
        expect(b.issuer).assertEqual(a.issuer);
        expect(b.type).assertEqual(a.type);
        expect(hexEncode(b.info.secret)).assertEqual(hexEncode(a.info.secret));
        expect(b.info.algo).assertEqual(a.info.algo);
        expect(b.info.digits).assertEqual(a.info.digits);
        expect(b.groups.length).assertEqual(a.groups.length);
      }
    });

    // ---------- 导出往返：加密（encryptVault -> importVault 逐位一致）----------
    it('export_encrypted_roundtrip', TestType.FUNCTION | Size.LARGETEST | Level.LEVEL1, async () => {
      const prims = frameworkPrimitives();
      const f = parseVaultFile(PLAIN_V1, randBytes);
      const c = parseContent(f.dbPlain as Record<string, Object | null>, randBytes).content;
      const exported = await encryptVault(prims, contentToJson(c), 'export-pw', randBytes);
      const out = await importVault(prims, exported, 'export-pw', randBytes);
      expect(out.content.entries.length).assertEqual(c.entries.length);
      expect(out.content.groups.length).assertEqual(c.groups.length);
      for (let i = 0; i < c.entries.length; i++) {
        expect(hexEncode(out.content.entries[i].info.secret)).assertEqual(hexEncode(c.entries[i].info.secret));
        expect(out.content.entries[i].name).assertEqual(c.entries[i].name);
        expect(out.content.entries[i].type).assertEqual(c.entries[i].type);
      }
      // 错误密码必须失败（否则加密形同虚设）
      let failed = false;
      try {
        await importVault(prims, exported, 'wrong-password', randBytes);
      } catch (e) {
        failed = true;
      }
      expect(failed).assertTrue();
    });
  });
}
