// 用 Node 参考端口复现真机导入链：reference/aegis_encrypted.json + 密码 test
const path = require('path');
const crypto = require('crypto');
const fs = require('fs');
const C = require(path.join(__dirname, 'dist', 'core', 'index.js'));

const prims = {
  async scrypt(password, salt, n, r, p, dkLen) {
    return new Uint8Array(crypto.scryptSync(Buffer.from(password), Buffer.from(salt), dkLen, { N: n, r, p, maxmem: 64*1024*1024 }));
  },
  async aesGcmDecrypt(key, iv, ciphertext, tag) {
    const d = crypto.createDecipheriv('aes-256-gcm', Buffer.from(key.data), Buffer.from(iv));
    d.setAuthTag(Buffer.from(tag));
    return new Uint8Array(Buffer.concat([d.update(Buffer.from(ciphertext)), d.final()]));
  },
  async aesGcmEncrypt(key, iv, plaintext) {
    const c = crypto.createCipheriv('aes-256-gcm', Buffer.from(key.data), Buffer.from(iv));
    const ct = Buffer.concat([c.update(Buffer.from(plaintext)), c.final()]);
    return { data: new Uint8Array(ct), tag: new Uint8Array(c.getAuthTag()), iv: new Uint8Array(iv) };
  },
  generateAesKey() { return new C.SymKey('AES', new Uint8Array(crypto.randomBytes(32))); },
  generateRandomBytes(len) { return new Uint8Array(crypto.randomBytes(len)); },
};
const rand = (len) => new Uint8Array(crypto.randomBytes(len));

async function main() {
  const raw = fs.readFileSync(path.join(__dirname, '..', '..', '..', 'reference', 'aegis_encrypted.json'), 'utf8');
  const file = C.parseVaultFile(raw, rand);
  console.log('isEncrypted:', C.isEncryptedFile(file));
  if (file.header && file.header.slots) {
    for (const s of file.header.slots) console.log('slot:', JSON.stringify({type:s.type,n:s.n,r:s.r,p:s.p,repaired:s.repaired,salt:s.salt,keylen:s.key.length/2,np:s.keyParams}));
  }
  console.log('params:', JSON.stringify(file.header.params));
  try {
    const outcome = await C.importVault(prims, raw, 'test', rand);
    console.log('OK entries:', outcome.content.entries.length, 'repaired:', outcome.repaired);
    for (const e of outcome.content.entries) console.log(' -', e.type, e.info && e.info.name, e.info && e.info.account_name);
  } catch (e) {
    console.error('IMPORT FAILED:', e.name, e.message);
    // step-by-step bisect
    const slots = file.header.slots;
    const slot = slots[0];
    const derived = await prims.scrypt(new Uint8Array(Buffer.from('test')), hexd(slot.salt), slot.n, slot.r, slot.p, 32);
    console.log('scrypt derived hex:', Buffer.from(derived).toString('hex'));
    try {
      const mk = await prims.aesGcmDecrypt(new C.SymKey('AES', derived), hexd(slot.keyParams.nonce), hexd(slot.key), hexd(slot.keyParams.tag));
      console.log('masterKey hex:', Buffer.from(mk).toString('hex'));
      const plain = await prims.aesGcmDecrypt(new C.SymKey('AES', mk), hexd(file.header.params.nonce), b64d(file.dbB64), hexd(file.header.params.tag));
      console.log('db plain length:', plain.length);
      console.log('db head:', Buffer.from(plain).toString('utf8').slice(0, 200));
    } catch (e2) {
      console.error('stepbisect FAILED:', e2.message);
    }
  }
}
function hexd(h){ return new Uint8Array(Buffer.from(h,'hex')); }
function b64d(b){ return new Uint8Array(Buffer.from(b,'base64')); }
main().catch(e=>{console.error('FATAL',e);process.exit(1)});
