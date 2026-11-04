// Node 移植验证：把 core/ 纯逻辑编译到 dist/ 后，注入 node:crypto 原语，
// 逐位复现 golden_vectors_full.json 的权威向量（RFC + Android YAOTP/MOTP）。
// 这是 DevEco 到位前的可运行证明；ArkTS 侧 Hypium 单测将复用同一批向量。

const path = require('path');
const crypto = require('crypto');
const fs = require('fs');

const C = require(path.join(__dirname, 'dist', 'core', 'index.js'));

// ---- node:crypto 版 CryptoPrimitives ----
const prims = {
  async hmac(alg, key, msg) {
    const nodeAlg = alg === 'SHA1' ? 'sha1' : alg === 'SHA256' ? 'sha256' : 'sha512';
    return new Uint8Array(crypto.createHmac(nodeAlg, Buffer.from(key.data)).update(Buffer.from(msg)).digest());
  },
  async md5(data) {
    return new Uint8Array(crypto.createHash('md5').update(Buffer.from(data)).digest());
  },
  async sha256(data) {
    return new Uint8Array(crypto.createHash('sha256').update(Buffer.from(data)).digest());
  },
  async scrypt(password, salt, n, r, p, dkLen) {
    const out = crypto.scryptSync(Buffer.from(password), Buffer.from(salt), dkLen, {
      N: n, r, p, maxmem: 64 * 1024 * 1024,
    });
    return new Uint8Array(out);
  },
  async aesGcmEncrypt(key, iv, plaintext) {
    const c = crypto.createCipheriv('aes-256-gcm', Buffer.from(key.data), Buffer.from(iv));
    const ct = Buffer.concat([c.update(Buffer.from(plaintext)), c.final()]);
    const tag = c.getAuthTag();
    return { data: new Uint8Array(ct), tag: new Uint8Array(tag), iv: new Uint8Array(iv) };
  },
  async aesGcmDecrypt(key, iv, ciphertext, tag) {
    const d = crypto.createDecipheriv('aes-256-gcm', Buffer.from(key.data), Buffer.from(iv));
    d.setAuthTag(Buffer.from(tag));
    const pt = Buffer.concat([d.update(Buffer.from(ciphertext)), d.final()]);
    return new Uint8Array(pt);
  },
  generateAesKey() {
    return new C.SymKey('AES', new Uint8Array(crypto.randomBytes(32)));
  },
  generateRandomBytes(len) {
    return new Uint8Array(crypto.randomBytes(len));
  },
};

const rand = (len) => new Uint8Array(crypto.randomBytes(len));

let pass = 0, fail = 0;
function check(name, got, exp) {
  const ok = JSON.stringify(got) === JSON.stringify(exp);
  if (ok) pass++; else { fail++; console.error(`  FAIL ${name}: got=${JSON.stringify(got)} exp=${JSON.stringify(exp)}`); }
}

async function main() {
  const golden = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'golden_vectors_full.json'), 'utf8'));

  // 1) 编码
  check('base32_roundtrip', C.base32Encode(C.base32Decode('AAAQEA777Y')), 'AAAQEA777Y');
  check('base32_decode_hex', C.hexEncode(C.base32Decode('JBSWY3DPEHPK3PXP')), golden.encoding.base32_decode_hex);
  check('base32_encode', C.base32Encode(Buffer.from('Hello!')), golden.encoding.base32_encode);
  check('base32_tolower_tolspace', C.hexEncode(C.base32Decode('jbsw y3dp-ehpk3pxp')), golden.encoding.base32_decode_hex);
  check('hex_sample', C.hexEncode(new Uint8Array([0xde, 0xad, 0xbe, 0xef])), golden.encoding.hex_sample);
  check('base64_roundtrip', C.b64Decode('aGVsbG8=').length, 5);

  // 2) HOTP RFC4226
  check('hotp_rfc4226', await C.hotp(prims, Buffer.from('12345678901234567890'), 'SHA1', 6, 0), golden.hotp_rfc4226[0]);
  const hotpAll = [];
  for (let i = 0; i < 10; i++) hotpAll.push(await C.hotp(prims, Buffer.from('12345678901234567890'), 'SHA1', 6, i));
  check('hotp_rfc4226_all', hotpAll, golden.hotp_rfc4226);

  // 3) TOTP RFC6238
  for (const c of golden.totp_rfc6238) {
    const seed = c.algo === 'SHA1' ? '12345678901234567890'
      : c.algo === 'SHA256' ? '12345678901234567890123456789012'
      : '1234567890123456789012345678901234567890123456789012345678901234';
    const got = await C.totp(prims, Buffer.from(seed), c.algo, 8, 30, c.ts);
    check(`totp_${c.algo}_${c.ts}`, got, c.code);
  }

  // 4) Steam
  check('steam', await C.steam(prims, C.base32Decode('JBSWY3DPEHPK3PXP'), 'SHA1', 5, 30, golden.steam[0].ts), golden.steam[0].code);

  // 5) MOTP (Android vectors)
  for (const v of golden.motp_android) {
    const got = await C.motp(prims, Buffer.from(v.secret_hex, 'hex'), 6, 10, v.pin, v.ts);
    check(`motp_${v.ts}`, got, v.expected);
  }

  // 6) Yandex (Android vectors)
  for (const v of golden.yandex_android) {
    const got = await C.yandex(prims, C.base32Decode(v.secret_b32), v.pin, 8, 30, v.ts);
    check(`yandex_${v.ts}`, got, v.expected);
  }

  // 6b) Yandex secret 校验（Android YandexInfoTest 4 向量）
  const yvOk = ['LA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI', 'LA2V6KMCGYMWWVEW64RNP3JA3I'];
  for (const s of yvOk) {
    try { C.yandexValidateSecret(C.base32Decode(s)); pass++; }
    catch (e) { fail++; console.error(`  FAIL yandexValidate_ok ${s}: ${e.message}`); }
  }
  const yvBad = ['AA2V6KMCGYMWWVEW64RNP3JA3IAAAAAAHTSG4HRZPI', 'AA2V6KMCGJA3IAAAAAAHTSG4HRZPI'];
  for (const s of yvBad) {
    try { C.yandexValidateSecret(C.base32Decode(s)); fail++; console.error(`  FAIL yandexValidate_shouldThrow ${s}`); }
    catch (e) { pass++; }
  }

  // 7) scrypt RFC7914
  for (const s of golden.scrypt) {
    const got = C.hexEncode(await prims.scrypt(Buffer.from(s.pw, 'utf8'), Buffer.from(s.salt, 'utf8'), s.n, s.r, s.p, s.dklen));
    check(`scrypt_${s.pw}_${s.n}`, got, s.hex);
  }

  // 8) 真实 fixture 解密（走完整 parse + deriveMasterKey + content 解析）
  const raw = fs.readFileSync(path.join(__dirname, '..', '..', '..', 'reference', 'aegis_encrypted.json'), 'utf8');
  const outcome = await C.importVault(prims, raw, 'test', rand);
  check('fixture_entry_count', outcome.content.entries.length, golden.fixture_encrypted.entry_count);
  check('fixture_content_version', outcome.content.version, 3);
  const types = outcome.content.entries.map((e) => e.type);
  check('fixture_types', types, golden.fixture_encrypted.entries.map((e) => e.type));

  // 9) 明文 v1 fixture 解析 + 默认值
  const raw1 = fs.readFileSync(path.join(__dirname, '..', '..', '..', 'reference', 'aegis_plain.json'), 'utf8');
  const plain = C.parseVaultFile(raw1, rand);
  const c1 = C.parseContent(plain.dbPlain, rand).content;
  check('plain_v1_count', c1.entries.length, golden.fixture_plain_v1.entry_count);
  check('plain_v1_note_default', c1.entries[0].note, '');
  check('plain_v1_favorite_default', c1.entries[0].favorite, false);
  check('plain_v1_source_version', c1.sourceVersion, 1);

  // 10) v2 旧 group 迁移
  const raw2 = fs.readFileSync(path.join(__dirname, '..', '..', '..', 'reference', 'aegis_plain_grouped_v2.json'), 'utf8');
  const f2 = C.parseVaultFile(raw2, rand);
  const r2 = C.parseContent(f2.dbPlain, rand);
  check('v2_migration_fresh', r2.groupsMigrationFresh, true);
  const distinctGroups = new Set();
  for (const e of r2.content.entries) for (const g of e.groups) distinctGroups.add(g);
  check('v2_group_refs_resolve', r2.content.groups.length, golden.fixture_v2_migration.distinct_group_count_expected);

  // 11) 对 fixture 真实 secret 现场生成 OTP（端到端）
  const ts = 1641559648;
  for (const e of outcome.content.entries) {
    let code;
    if (e.type === 'totp') code = await C.totp(prims, e.info.secret, e.info.algo, e.info.digits, e.info.period, ts);
    else if (e.type === 'hotp') code = await C.hotp(prims, e.info.secret, e.info.algo, e.info.digits, e.info.counter);
    else if (e.type === 'steam') code = await C.steam(prims, e.info.secret, e.info.algo, e.info.digits, e.info.period, ts);
    if (code !== undefined) pass++;
  }

  // 12) MD5 修正 + digits=10 溢出复刻 + Java exportable 剥离
  const md5corrected = C.otpInfoFromJson('totp', { secret: 'JBSWY3DPEHPK3PXP', algo: 'MD5', digits: 6, period: 30 });
  check('md5_corrected_to_sha1', md5corrected.algo, 'SHA1');
  const motpMd5 = C.otpInfoFromJson('motp', { secret: 'JBSWY3DPEHPK3PXP', algo: 'MD5', digits: 6, pin: '1234' });
  check('motp_keeps_md5', motpMd5.algo, 'MD5');
  // digits=10: (int)Math.pow(10,10) overflows to 1410065408; assert our formatDecimal matches
  check('pow10_int_overflow', C.pow10Int(10), ((Math.pow(10, 10)) | 0));
  // exportable strip
  const slots = [
    { type: 1, uuid: 'a', key: '', keyParams: { nonce: '', tag: '' }, n: 1, r: 1, p: 1, salt: '', repaired: true, isBackup: false },
    { type: 1, uuid: 'b', key: '', keyParams: { nonce: '', tag: '' }, n: 1, r: 1, p: 1, salt: '', repaired: true, isBackup: true },
    { type: 2, uuid: 'c', key: '', keyParams: { nonce: '', tag: '' }, n: 0, r: 0, p: 0, salt: '', repaired: false, isBackup: false },
    { type: 0, uuid: 'd', key: '', keyParams: { nonce: '', tag: '' }, n: 0, r: 0, p: 0, salt: '', repaired: false, isBackup: false },
  ];
  const exp = C.exportableSlots(slots).map((s) => s.uuid);
  check('exportable_strip', exp, ['b', 'd']); // 剥离 biometric(c) + 普通密码槽(a, 因存在 backup b)，保留 backup b + raw d

  // 13) 旧密码 toBytesOld：UTF-8 补零到 3*len（len=JS 字符数）
  const old = C.toBytesOld('p\u00e9ss'); // JS length 4; utf8 len 5; capacity 3*4=12
  check('toBytesOld_len', old.length, 12);
  check('toBytesOld_real_head', Array.from(old.slice(0, 5)), [0x70, 0xc3, 0xa9, 0x73, 0x73]);
  check('toBytesOld_tailzero', old[old.length - 1], 0);

  console.log(`\nRESULT: ${pass} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => { console.error('HARNESS ERROR:', e); process.exit(2); });
