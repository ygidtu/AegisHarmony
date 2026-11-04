// VaultStore：应用级 vault 状态中枢（A 阶段）。
// 状态机：empty -> (import) unlocked；locked <- (lock/启动) -> (unlock) unlocked。
// 持久化策略：加密备份**原样**写入应用沙箱（filesDir/vault.json）；
// 明文导入 -> 用所设密码加密后落盘（磁盘永不留明文）。
// masterKey/content 只存内存；lock() 清零。

import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AutoBackup } from './AutoBackup';
import {
  CryptoPrimitives, VaultContentModel, VaultEntryModel, VaultGroupModel, SlotModel,
  JsonObject, RandomSource, SymKey,
  parseVaultFile, isEncryptedFile, parseContent, deriveMasterKey,
  encryptVault, encryptVaultWithKey, changePasswordSlot, contentToJson, AuthError,
  hexDecode, b64Decode, utf8Decode, utf8Encode, uuidV4,
} from '../core/index';

export type StoreStatus = 'empty' | 'locked' | 'unlocked';

/** 分组行视图（含用量统计），供 GroupManager / EntryDetail 消费 */
export interface VaultGroupRow {
  uuid: string;
  name: string;
  usage: number;
}

/** 解锁密钥与当前保管库不匹配（典型：重新导入后仍用旧生物槽） */
export class StaleKeyError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'StaleKeyError';
  }
}

const FILE_NAME = 'vault.json';
const CHUNK = 64 * 1024;
const DOMAIN = 0x0000;
const TAG = 'AegisVault';

export class VaultStore {
  private static inst: VaultStore | null = null;
  static instance(): VaultStore {
    if (VaultStore.inst === null) {
      VaultStore.inst = new VaultStore();
    }
    return VaultStore.inst;
  }

  status: StoreStatus = 'empty';
  content: VaultContentModel | null = null;
  slots: SlotModel[] = [];
  masterKey: Uint8Array | null = null;
  fileName: string = '';
  /** 每次状态变更递增，UI 用它驱动刷新 */
  revision: number = 0;

  private filePath: string = '';
  private prims: CryptoPrimitives | null = null;
  private rand: RandomSource | null = null;

  init(prims: CryptoPrimitives, rand: RandomSource, filesDir: string): void {
    this.prims = prims;
    this.rand = rand;
    this.filePath = `${filesDir}/${FILE_NAME}`;
    this.reloadStatus();
  }

  private P(): CryptoPrimitives {
    if (this.prims === null) {
      throw new Error('VaultStore not initialized');
    }
    return this.prims;
  }

  private R(): RandomSource {
    if (this.rand === null) {
      throw new Error('VaultStore not initialized');
    }
    return this.rand;
  }

  // ---------- 磁盘读写（与 FileIO 同一套原语） ----------
  private readDiskText(): string | null {
    try {
      if (!fileIo.accessSync(this.filePath)) {
        return null;
      }
      const file = fileIo.openSync(this.filePath, fileIo.OpenMode.READ_ONLY);
      try {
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
        fileIo.closeSync(file);
      }
    } catch (e) {
      return null;
    }
  }

  private writeDiskText(text: string): void {
    const file = fileIo.openSync(
      this.filePath,
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
    );
    try {
      // writeSync 只接受 ArrayBuffer | string；直接写字符串，避免 Uint8Array 触发
      // "invalid array buffer or options"（旧实现传 utf8Encode 的 Uint8Array 导致写入失败）。
      fileIo.writeSync(file.fd, text);
    } finally {
      fileIo.closeSync(file);
    }
  }

  /**
   * 磁盘上 vault.json 的原始文本（密文，由「主密码派生槽」包裹）。
   *
   * 用途：「导出加密备份」在用户不另设备份密码时直接把它拷出去——文件本身就是
   * 主密码加密的，主密码即可打开，也兼容 Android Aegis；不需要重新派生 masterKey，
   * 更不必再把主密码要一遍（应用平时并不保存主密码原文）。
   */
  vaultFileText(): string | null {
    return this.readDiskText();
  }

  /** 启动/复位：文件在则 locked（等密码）；不在则 empty */
  private reloadStatus(): void {
    const text = this.readDiskText();
    if (text === null || text.length === 0) {
      this.status = 'empty';
    } else {
      this.status = 'locked';
    }
    this.revision++;
  }

  // ---------- 内部：一次性 derive + 解密 db ----------
  private async decryptWithPassword(raw: string, password: string): Promise<void> {
    const prims = this.P();
    const rand = this.R();
    const file = parseVaultFile(raw, rand);
    const slots = file.header.slots as SlotModel[];
    const params = file.header.params!;
    hilog.info(DOMAIN, TAG, 'decrypt: encrypted=%{public}s slots=%{public}d dbB64len=%{public}d pwlen=%{public}d',
      String(isEncryptedFile(file)), slots.length, (file.dbB64 ?? '').length, password.length);
    const d = await deriveMasterKey(prims, slots, password);
    hilog.info(DOMAIN, TAG, 'decrypt: masterKey derived, repaired=%{public}s', String(d.repaired));
    const dbBytes = b64Decode(file.dbB64!);
    const plain = await prims.aesGcmDecrypt(
      new SymKey('AES', d.masterKey), hexDecode(params.nonce), dbBytes, hexDecode(params.tag)
    );
    hilog.info(DOMAIN, TAG, 'decrypt: db plain bytes=%{public}d', plain.length);
    const contentObj = JSON.parse(utf8Decode(plain)) as JsonObject;
    this.slots = slots;
    this.masterKey = d.masterKey;
    this.content = parseContent(contentObj, rand).content;
    hilog.info(DOMAIN, TAG, 'decrypt: content parsed entries=%{public}d', this.content.entries.length);
  }

  // ---------- 操作 ----------
  /** 导入备份文本。加密 -> 验证密码后原样落盘并解锁；明文 -> 设主密码加密落盘。 */
  async importFromText(raw: string, password: string, name: string): Promise<void> {
    const prims = this.P();
    const rand = this.R();
    const file = parseVaultFile(raw, rand);
    if (isEncryptedFile(file)) {
      await this.decryptWithPassword(raw, password); // 密码错误会抛 AuthError
      this.writeDiskText(raw); // 原样保留（含 backup 槽等）
    } else {
      const parsed = parseContent(file.dbPlain as JsonObject, rand);
      const encText = await encryptVault(prims, contentToJson(parsed.content), password, rand);
      await this.decryptWithPassword(encText, password);
      this.writeDiskText(encText);
    }
    this.fileName = name;
    this.status = 'unlocked';
    this.revision++;
  }

  /** 启动解锁：读盘 -> derive + 解密 */
  async unlock(password: string): Promise<void> {
    const text = this.readDiskText();
    if (text === null) {
      throw new AuthError('NO_VAULT_FILE');
    }
    await this.decryptWithPassword(text, password);
    this.status = 'unlocked';
    this.revision++;
  }

  /** 生物解锁：masterKey 已由 HUKS 包裹槽解出，跳过密码槽派生，直接解 db */
  async unlockWithMasterKey(masterKey: Uint8Array): Promise<void> {
    const text = this.readDiskText();
    if (text === null) {
      throw new AuthError('NO_VAULT_FILE');
    }
    const prims = this.P();
    const rand = this.R();
    const file = parseVaultFile(text, rand);
    if (!isEncryptedFile(file)) {
      throw new AuthError('VAULT_NOT_ENCRYPTED');
    }
    const params = file.header.params!;
    const dbBytes = b64Decode(file.dbB64!);
    let plain: Uint8Array;
    try {
      plain = await prims.aesGcmDecrypt(
        new SymKey('AES', masterKey), hexDecode(params.nonce), dbBytes, hexDecode(params.tag)
      );
    } catch (e) {
      // 生物槽包裹的 masterKey 与当前 db 不匹配（保管库已重新导入/替换）
      hilog.warn(DOMAIN, TAG, 'unlockWithMasterKey: gcm failed -> stale bio slot');
      throw new StaleKeyError('解锁密钥与当前保管库不匹配（保管库已更换），请用主密码解锁后在设置中重新启用生物解锁');
    }
    const contentObj = JSON.parse(utf8Decode(plain)) as JsonObject;
    this.slots = file.header.slots as SlotModel[];
    this.masterKey = masterKey;
    this.content = parseContent(contentObj, rand).content;
    this.fileName = '生物解锁';
    this.status = 'unlocked';
    this.revision++;
    hilog.info(DOMAIN, TAG, 'bio unlock ok entries=%{public}d', this.content.entries.length);
  }

  /** 锁定：清内存敏感数据，磁盘保持加密原样 */
  lock(): void {
    if (this.masterKey !== null) {
      this.masterKey.fill(0);
    }
    this.masterKey = null;
    this.content = null;
    this.slots = [];
    if (this.status !== 'empty') {
      this.status = 'locked';
    }
    this.revision++;
  }

  /** 条目增删改后调用：用现有 masterKey 重加密落盘 */
  async save(): Promise<void> {
    if (this.status !== 'unlocked' || this.content === null || this.masterKey === null) {
      throw new Error('cannot save: vault not unlocked');
    }
    const prims = this.P();
    const obj = contentToJson(this.content) as JsonObject;
    const text = await encryptVaultWithKey(prims, this.slots, this.masterKey, obj);
    this.writeDiskText(text);
    this.revision++;
    // 自动备份：内容变更驱动，不阻塞保存流程，失败只记日志
    this.maybeAutoBackup(obj);
  }

  /**
   * 内容变更驱动的自动备份。
   *
   * 判重依据是「明文内容」的指纹，而不是加密后的字节——GCM 每次 nonce 随机，
   * 同一份内容两次加密结果不同，用密文判重会永远认为"变了"。
   * 库没变就不写，避免天天备份一份完全相同的东西；
   * 2 秒防抖用于把密集操作（批量分组、连续编辑）合并成一次真实变更。
   */
  private maybeAutoBackup(obj: JsonObject): void {
    if (this.status !== 'unlocked' || this.content === null) {
      return;
    }
    if (!AutoBackup.isOn() || !AutoBackup.hasTarget()) {
      return;
    }
    const hash = AutoBackup.contentHash(JSON.stringify(obj));
    if (!AutoBackup.isNewContent(hash)) {
      return;
    }
    if (this.backupTimer >= 0) {
      clearTimeout(this.backupTimer);
    }
    this.backupTimer = setTimeout((): void => {
      this.backupTimer = -1;
      this.runAutoBackup();
    }, 2000);
  }

  private backupTimer: number = -1;

  /**
   * 真正写快照：重新取当前内容并再次判重（防抖期间可能又改过），保证落盘的是最新状态。
   * 未设备份密码 → 直接复制当前加密库字节（主密码即可打开，兼容 Android Aegis）；
   * 已设备份密码 → 用该密码重新封装一份（独立口令，可交给别人代为保管）。
   */
  private runAutoBackup(): void {
    if (this.status !== 'unlocked' || this.content === null) {
      return;
    }
    const obj = contentToJson(this.content) as JsonObject;
    const hash = AutoBackup.contentHash(JSON.stringify(obj));
    if (!AutoBackup.isNewContent(hash)) {
      return;
    }
    const pw = AutoBackup.password();
    if (pw.length === 0) {
      let text = '';
      try {
        text = fileIo.readTextSync(this.filePath);
      } catch (e) {
        hilog.warn(0xA6E1, 'AegisBackup', 'auto backup read failed: %{public}s', (e as Error).message);
        return;
      }
      this.commitBackup(text, hash);
      return;
    }
    encryptVault(this.P(), obj, pw, this.rand)
      .then((t: string): void => {
        this.commitBackup(t, hash);
      })
      .catch((e: Error): void => {
        hilog.warn(0xA6E1, 'AegisBackup', 'auto backup (re-encrypt) failed: %{public}s', e.message);
      });
  }

  private commitBackup(text: string, hash: string): void {
    AutoBackup.writeSnapshot(text)
      .then((): void => {
        AutoBackup.markDone(Date.now(), hash);
        AutoBackup.prune();
      })
      .catch((e: Error): void => {
        hilog.warn(0xA6E1, 'AegisBackup', 'auto backup failed: %{public}s', e.message);
      });
  }

  /**
   * 立即备份一次。force=false 时仅当内容确有变化才写（切后台调用）；
   * 返回快照文件名，未执行返回空串。
   */
  async autoBackupNow(force: boolean): Promise<string> {
    if (this.status !== 'unlocked' || this.content === null || this.masterKey === null) {
      return '';
    }
    if (!AutoBackup.hasTarget()) {
      return '';
    }
    // 取消排队中的防抖任务：马上要写，避免重复
    if (this.backupTimer >= 0) {
      clearTimeout(this.backupTimer);
      this.backupTimer = -1;
    }
    try {
      const obj = contentToJson(this.content) as JsonObject;
      const hash = AutoBackup.contentHash(JSON.stringify(obj));
      if (!force && !AutoBackup.isNewContent(hash)) {
        return '';
      }
      const pw = AutoBackup.password();
      let text = '';
      if (pw.length === 0) {
        text = fileIo.readTextSync(this.filePath);
      } else {
        text = await encryptVault(this.P(), obj, pw, this.rand);
      }
      const name = await AutoBackup.writeSnapshot(text);
      AutoBackup.markDone(Date.now(), hash);
      AutoBackup.prune();
      return name;
    } catch (e) {
      hilog.warn(0xA6E1, 'AegisBackup', 'manual backup failed: %{public}s', (e as Error).message);
      throw e as Error;
    }
  }

  /** 修改主密码：替换 type=1 非备份槽，masterKey 不变 */
  async changePassword(newPassword: string): Promise<void> {
    if (this.status !== 'unlocked' || this.masterKey === null) {
      throw new Error('cannot change password: vault not unlocked');
    }
    const prims = this.P();
    const rand = this.R();
    const newSlot = await changePasswordSlot(prims, this.masterKey, newPassword, rand);
    const kept: SlotModel[] = [];
    for (const s of this.slots) {
      if (s.type === 1 && !s.isBackup) {
        continue; // 旧主密码槽
      }
      kept.push(s);
    }
    kept.push(newSlot);
    // 写盘前自检：用新槽 + 新密码重新派生一次，必须还原出同一个 masterKey。
    // 否则说明新槽封装有误，此时直接报错退出，保险库保持原样（避免写入后彻底无法解锁）。
    try {
      const check = await deriveMasterKey(prims, kept, newPassword);
      const cur = this.masterKey;
      let same = cur !== null && check.masterKey.length === cur.length;
      if (same && cur !== null) {
        for (let i = 0; i < cur.length; i++) {
          if (check.masterKey[i] !== cur[i]) {
            same = false;
            break;
          }
        }
      }
      if (!same) {
        throw new Error('新密码自检失败：派生密钥与原主密钥不一致，已放弃写入');
      }
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'changePassword self-check failed: %{public}s', (e as Error).message);
      throw new Error('修改主密码失败（新槽位自检未通过），保险库未被修改：' + (e as Error).message);
    }
    this.slots = kept;
    await this.save();
  }

  // ---------- 查询（UI 用） ----------
  findEntry(uuid: string): VaultEntryModel | null {
    if (this.content === null) {
      return null;
    }
    for (const e of this.content.entries) {
      if (e.uuid === uuid) {
        return e;
      }
    }
    return null;
  }

  entryCount(): number {
    return this.content === null ? 0 : this.content.entries.length;
  }

  groupCount(): number {
    return this.content === null ? 0 : this.content.groups.length;
  }

  /** 新增条目（扫码/深链导入用）。同 uuid 拒绝；重复 secret+label 也拒绝并返回 false */
  addEntry(e: VaultEntryModel): boolean {
    if (this.content === null) {
      return false;
    }
    for (const x of this.content.entries) {
      if (x.uuid === e.uuid) {
        return false;
      }
      if (x.info.secretB32 === e.info.secretB32 && x.name === e.name && x.issuer === e.issuer) {
        return false;
      }
    }
    this.content.entries.push(e);
    this.revision++;
    return true;
  }

  removeEntry(uuid: string): void {
    if (this.content === null) {
      return;
    }
    const kept: VaultEntryModel[] = [];
    for (const e of this.content.entries) {
      if (e.uuid !== uuid) {
        kept.push(e);
      }
    }
    this.content.entries = kept;
    this.revision++;
  }

  /** 批量删除：一次改完再统一落盘，避免逐条 save() 触发多次加密与备份 */
  removeEntries(uuids: string[]): number {
    if (this.content === null || uuids.length === 0) {
      return 0;
    }
    const kept: VaultEntryModel[] = [];
    let n = 0;
    for (const e of this.content.entries) {
      if (uuids.includes(e.uuid)) {
        n++;
      } else {
        kept.push(e);
      }
    }
    if (n > 0) {
      this.content.entries = kept;
      this.revision++;
    }
    return n;
  }

  /**
   * 自定义排序：把第 from 条挪到第 to 条的位置（下标均基于 content.entries）。
   *
   * 契约里 entries 的数组顺序就是「自定义排序」，所以这里做的只有 splice 搬移，
   * 不重排任何字段——导出备份时顺序也随之一致。
   */
  moveEntryTo(from: number, to: number): boolean {
    if (this.content === null) {
      return false;
    }
    const list = this.content.entries;
    if (from < 0 || to < 0 || from >= list.length || to >= list.length) {
      return false;
    }
    if (from === to) {
      return false;
    }
    const moved = list.splice(from, 1)[0];
    list.splice(to, 0, moved);
    this.revision++;
    return true;
  }

  // ---------- 分组管理（对齐 Android GroupsActivity / 条目分组勾选） ----------

  listGroups(): VaultGroupModel[] {
    return this.content === null ? [] : this.content.groups;
  }

  listGroupRows(): VaultGroupRow[] {
    const out: VaultGroupRow[] = [];
    for (const g of this.listGroups()) {
      out.push({ uuid: g.uuid, name: g.name, usage: this.groupUsage(g.uuid) });
    }
    return out;
  }

  findGroup(uuid: string): VaultGroupModel | null {
    if (this.content === null) {
      return null;
    }
    for (const g of this.content.groups) {
      if (g.uuid === uuid) {
        return g;
      }
    }
    return null;
  }

  /** 新建分组；空名或重名返回 null */
  createGroup(name: string): string | null {
    if (this.content === null) {
      return null;
    }
    const trimmed = name.trim();
    if (trimmed.length === 0) {
      return null;
    }
    for (const g of this.content.groups) {
      if (g.name === trimmed) {
        return null;
      }
    }
    const gid = uuidV4(this.R());
    const grp: VaultGroupModel = { uuid: gid, name: trimmed };
    this.content.groups.push(grp);
    this.revision++;
    return gid;
  }

  renameGroup(uuid: string, name: string): boolean {
    const g = this.findGroup(uuid);
    if (g === null) {
      return false;
    }
    const trimmed = name.trim();
    if (trimmed.length === 0) {
      return false;
    }
    g.name = trimmed;
    this.revision++;
    return true;
  }

  /** 删除分组并从所有条目解除引用 */
  /** 拖拽排序：把 from 位置的分组移动到 to 位置 */
  moveGroupTo(from: number, to: number): boolean {
    if (this.content === null) {
      return false;
    }
    const arr = this.content.groups;
    if (from < 0 || from >= arr.length || to < 0 || to >= arr.length || from === to) {
      return false;
    }
    const moved: VaultGroupModel = arr[from];
    arr.splice(from, 1);
    arr.splice(to, 0, moved);
    this.revision++;
    return true;
  }

  /** 调整分组显示顺序：delta=-1 上移，+1 下移；越界返回 false */
  moveGroup(uuid: string, delta: number): boolean {
    if (this.content === null) {
      return false;
    }
    const arr = this.content.groups;
    let i = -1;
    for (let k = 0; k < arr.length; k++) {
      if (arr[k].uuid === uuid) {
        i = k;
        break;
      }
    }
    if (i < 0) {
      return false;
    }
    const j = i + delta;
    if (j < 0 || j >= arr.length) {
      return false;
    }
    const tmp: VaultGroupModel = arr[i];
    arr[i] = arr[j];
    arr[j] = tmp;
    this.revision++;
    return true;
  }

  deleteGroup(uuid: string): void {
    if (this.content === null) {
      return;
    }
    this.content.groups = this.content.groups.filter((g: VaultGroupModel): boolean => g.uuid !== uuid);
    for (const e of this.content.entries) {
      e.groups = e.groups.filter((gu: string): boolean => gu !== uuid);
    }
    this.revision++;
  }

  /** 条目勾选/取消分组 */
  toggleEntryGroup(entryUuid: string, groupUuid: string): void {
    const e = this.findEntry(entryUuid);
    if (e === null || this.findGroup(groupUuid) === null) {
      return;
    }
    if (e.groups.includes(groupUuid)) {
      e.groups = e.groups.filter((gu: string): boolean => gu !== groupUuid);
    } else {
      e.groups.push(groupUuid);
    }
    this.revision++;
  }

  entryInGroup(entryUuid: string, groupUuid: string): boolean {
    const e = this.findEntry(entryUuid);
    return e !== null && e.groups.includes(groupUuid);
  }

  ungroupedCount(): number {
    if (this.content === null) {
      return 0;
    }
    let n = 0;
    for (const e of this.content.entries) {
      if (e.groups.length === 0) {
        n++;
      }
    }
    return n;
  }

  groupUsage(groupUuid: string): number {
    if (this.content === null) {
      return 0;
    }
    let n = 0;
    for (const e of this.content.entries) {
      if (e.groups.includes(groupUuid)) {
        n++;
      }
    }
    return n;
  }

  /** 批量加/减分组；返回处理条目数 */
  applyGroupsBulk(entryUuids: string[], groupUuids: string[], addToGroup: boolean): number {
    let n = 0;
    for (const eu of entryUuids) {
      const e = this.findEntry(eu);
      if (e === null) {
        continue;
      }
      for (const gu of groupUuids) {
        if (this.findGroup(gu) === null) {
          continue;
        }
        if (addToGroup) {
          if (!e.groups.includes(gu)) {
            e.groups.push(gu);
          }
        } else {
          e.groups = e.groups.filter((x: string): boolean => x !== gu);
        }
      }
      n++;
    }
    if (n > 0) {
      this.revision++;
    }
    return n;
  }

  groupNamesOf(entryUuid: string): string {
    const e = this.findEntry(entryUuid);
    if (e === null) {
      return '';
    }
    const names: string[] = [];
    for (const gu of e.groups) {
      const g = this.findGroup(gu);
      if (g !== null) {
        names.push(g.name);
      }
    }
    return names.join('、');
  }
}
