// 自动备份：保管库内容一变更就写一份滚动快照，存哪里由用户自己决定。
//
// 设计要点：
//  1) 触发改为「内容变更」驱动，不再按小时轮询——库没变时天天备份没有任何意义。
//     VaultStore.save() 之后用内容 hash 判重，2 秒防抖把密集操作合并成一次。
//  2) 目的地二选一，两种选择的真实代价都明确写在设置页里，由用户权衡：
//       - 应用私有目录：不需要任何授权、最稳，但**卸载应用会连同备份一起删除**；
//       - 自选文件夹（公共目录）：卸载不丢、可被文件管理器和其他应用看到，
//         因此**有泄露风险**（文件本身仍加密，但请尽量选私人目录）。
//  3) 公共目录的写权限靠 picker.DocumentSelectMode.FOLDER 选目录 +
//     fileShare.persistPermission 持久化（依赖 ohos.permission.FILE_ACCESS_PERSIST），
//     应用重启后再 activatePermission 激活，不需要每次重新授权。
//  4) 【重要】picker 返回的是一个 **URI**，而 URI 一旦被字符串拼接就不再处于授权范围
//     （官方错误码 13900001 明确写「URI 路径不推荐进行拼接，拼接后的 URI 默认未授权」）。
//     上一版就是直接 `uri + '/文件名'` 去 openSync，于是「选目录」永远报不可写，
//     而「另存」走的是 picker.save 返回的单文件 URI，天然可写——这正是两者表现不一致的原因。
//     现在改为先用 fileUri.FileUri(uri).path 换成真实路径再读写，探针写入两种形式都试，
//     哪种通就记下哪种（dirKind），不把「能不能写」交给运气。
//  5) 快照就是当前 vault.json 的字节副本：主密码即可在本应用或 Android Aegis 导入；
//     若用户设了「备份密码」，则改为用该密码重新封装一份。
//  6) 外部目录不支持 listFile 时回退到自维护的清单（prefs 里的换行分隔文件名），
//     保证「列表 / 清理 / 滚动保留」在选择公共目录后依然可用。

import { preferences } from '@kit.ArkData';
import { fileIo, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xA6E1;
const TAG = 'AegisBackup';
const PREF_NAME = 'aegis_settings';
const K_ON = 'autoBkOn';
const K_MODE = 'autoBkMode';
const K_URI = 'autoBkUri';
const K_IO = 'autoBkIoKind';
const K_KEEP = 'autoBkKeep';
const K_NAMING = 'autoBkNaming';
const K_LAST = 'autoBkLastAt';
const K_PW = 'autoBkPw';
const K_HASH = 'autoBkHash';
const K_INDEX = 'autoBkIndex';

export const KEEP_OPTIONS: number[] = [3, 5, 10];
export const DEFAULT_KEEP = 5;
export const MODE_SANDBOX = 'sandbox';
export const MODE_EXTERNAL = 'external';
/** 版本策略：时间戳多份（滚动保留） / 固定文件名覆盖（永远只有一份最新的） */
export const NAMING_TIMESTAMP = 'timestamp';
export const NAMING_SINGLE = 'single';
/** 固定文件名策略下唯一的快照名 */
export const FIXED_NAME = 'aegis-backup.json';
/** 对外部目录的实际读写方式：真实路径（首选）或原始 URI（兜底） */
const IO_PATH = 'path';
const IO_URI = 'uri';

// fileShare.OperationMode 的数值位。CREATE/DELETE/RENAME 是 API 20 才有的枚举成员，
// 工程 compatibleSdkVersion 是 18，直接写枚举会带来版本门槛，因此按位手写并做降级重试。
const MODE_READ = 0b1;
const MODE_WRITE = 0b10;
const MODE_CREATE = 0b100;
const MODE_DELETE = 0b1000;

export interface SnapshotInfo {
  name: string;
  size: number;
  ts: number;
}

interface ProbeResult {
  kind: string;
  dir: string;
  error: string;
}

export class AutoBackup {
  private static pref: preferences.Preferences | null = null;
  /** 供 statusText/dirLabel 等「拼给人看」的地方取当前语言文案（由 EntryAbility 注入） */
  private static rm: resourceManager.ResourceManager | null = null;
  private static sandboxDir: string = '';
  private static mode: string = MODE_SANDBOX;
  private static extUri: string = '';
  private static extDir: string = '';
  private static ioKind: string = '';
  private static on: boolean = false;
  private static keep: number = DEFAULT_KEEP;
  private static naming: string = NAMING_TIMESTAMP;
  private static last: number = 0;
  private static pw: string = '';
  private static lastHash: string = '';
  private static index: string[] = [];

  /** EntryAbility.onCreate 调用 */
  static async init(ctx: common.Context): Promise<void> {
    AutoBackup.rm = ctx.resourceManager;
    AutoBackup.sandboxDir = `${ctx.filesDir}/backups`;
    try {
      if (!fileIo.accessSync(AutoBackup.sandboxDir)) {
        fileIo.mkdirSync(AutoBackup.sandboxDir, true);
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'mkdir backups failed: %{public}s', (e as Error).message);
    }
    try {
      const p = await preferences.getPreferences(ctx, PREF_NAME);
      AutoBackup.pref = p;
      const vOn = await p.get(K_ON, false);
      const vMode = await p.get(K_MODE, MODE_SANDBOX);
      const vUri = await p.get(K_URI, '');
      const vIo = await p.get(K_IO, IO_PATH);
      const vK = await p.get(K_KEEP, DEFAULT_KEEP);
      const vN = await p.get(K_NAMING, NAMING_TIMESTAMP);
      const vL = await p.get(K_LAST, 0);
      const vP = await p.get(K_PW, '');
      const vH = await p.get(K_HASH, '');
      const vIdx = await p.get(K_INDEX, '');
      AutoBackup.on = vOn === true;
      AutoBackup.mode = typeof vMode === 'string' && (vMode as string) === MODE_EXTERNAL ? MODE_EXTERNAL : MODE_SANDBOX;
      AutoBackup.extUri = typeof vUri === 'string' ? AutoBackup.trimSlash(vUri as string) : '';
      AutoBackup.ioKind = typeof vIo === 'string' ? vIo as string : IO_PATH;
      AutoBackup.keep = AutoBackup.normKeep(typeof vK === 'number' ? vK as number : DEFAULT_KEEP);
      AutoBackup.naming = typeof vN === 'string' && (vN as string) === NAMING_SINGLE
        ? NAMING_SINGLE : NAMING_TIMESTAMP;
      AutoBackup.last = typeof vL === 'number' ? vL as number : 0;
      AutoBackup.pw = typeof vP === 'string' ? vP as string : '';
      AutoBackup.lastHash = typeof vH === 'string' ? vH as string : '';
      AutoBackup.index = AutoBackup.parseIndex(typeof vIdx === 'string' ? vIdx as string : '');
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'pref load failed: %{public}s', (e as Error).message);
    }
    AutoBackup.extDir = AutoBackup.resolveDir(AutoBackup.extUri, AutoBackup.ioKind);
    await AutoBackup.reactivate();
  }

  // ---------- URI / 路径 ----------

  private static trimSlash(p: string): string {
    let s = p;
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /**
   * picker 给的是 URI，实际读写优先用真实路径。
   *
   * 为什么不用 URI 拼接：官方错误码 13900001 的说明明确写了「URI 路径不推荐进行拼接，
   * 拼接后的 URI 默认未授权」。选中的是目录，要往目录里投递新文件就必然得拼文件名，
   * 于是 openSync(rootUri + '/x.json') 会稳定失败——这就是「文件夹不可写」的根因。
   * 换成 fileUri.FileUri(uri).path 之后，落地到 /storage/Users/... 这类真实路径，
   * 目录级授权（picker 临时授权 + persistPermission 持久化）对该路径下的文件生效。
   */
  private static resolveDir(uri: string, kind: string): string {
    if (uri.length === 0) {
      return '';
    }
    if (kind === IO_URI) {
      return uri;
    }
    try {
      const p = new fileUri.FileUri(uri).path;
      if (typeof p === 'string' && p.length > 0) {
        return AutoBackup.trimSlash(p);
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'uri->path failed: %{public}s', (e as Error).message);
    }
    return uri;
  }

  /** 错误信息统一带上 errno，出问题时能直接从提示里看懂是权限还是路径 */
  /** 资源取成字符串（AutoBackup 不参与 UI，但文案最终会显示在设置页） */
  private static res(key: Resource): string {
    if (AutoBackup.rm === null) {
      return '';
    }
    try {
      return AutoBackup.rm.getStringSync(key.id);
    } catch (e) {
      return '';
    }
  }

  private static errText(e: Error): string {
    const be = e as BusinessError;
    const code = typeof be.code === 'number' ? `${be.code}` : '';
    const msg = typeof be.message === 'string' && be.message.length > 0 ? be.message : 'unknown';
    return code.length > 0 ? `${code} ${msg}` : msg;
  }

  private static parseIndex(text: string): string[] {
    const out: string[] = [];
    if (text.length === 0) {
      return out;
    }
    for (const line of text.split('\n')) {
      const t = line.trim();
      if (t.length > 0) {
        out.push(t);
      }
    }
    return out;
  }

  private static indexText(): string {
    return AutoBackup.index.join('\n');
  }

  private static addIndex(name: string): void {
    if (!AutoBackup.index.includes(name)) {
      AutoBackup.index.push(name);
    }
  }

  private static dropIndex(name: string): void {
    const next: string[] = [];
    for (const n of AutoBackup.index) {
      if (n !== name) {
        next.push(n);
      }
    }
    AutoBackup.index = next;
  }

  private static normKeep(v: number): number {
    for (const o of KEEP_OPTIONS) {
      if (o === v) {
        return v;
      }
    }
    return DEFAULT_KEEP;
  }

  private static async flush(): Promise<void> {
    if (AutoBackup.pref === null) {
      return;
    }
    try {
      await AutoBackup.pref.put(K_ON, AutoBackup.on);
      await AutoBackup.pref.put(K_MODE, AutoBackup.mode);
      await AutoBackup.pref.put(K_URI, AutoBackup.extUri);
      await AutoBackup.pref.put(K_IO, AutoBackup.ioKind);
      await AutoBackup.pref.put(K_KEEP, AutoBackup.keep);
      await AutoBackup.pref.put(K_NAMING, AutoBackup.naming);
      await AutoBackup.pref.put(K_LAST, AutoBackup.last);
      await AutoBackup.pref.put(K_PW, AutoBackup.pw);
      await AutoBackup.pref.put(K_HASH, AutoBackup.lastHash);
      await AutoBackup.pref.put(K_INDEX, AutoBackup.indexText());
      await AutoBackup.pref.flush();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'pref flush failed: %{public}s', (e as Error).message);
    }
  }

  // ---------- 开关 / 目的地 ----------

  static isOn(): boolean {
    return AutoBackup.on;
  }

  static async setOn(v: boolean): Promise<void> {
    AutoBackup.on = v;
    await AutoBackup.flush();
  }

  static isExternal(): boolean {
    return AutoBackup.mode === MODE_EXTERNAL && AutoBackup.extUri.length > 0;
  }

  static externalUri(): string {
    return AutoBackup.extUri;
  }

  /** 当前是否已有可写的备份目的地 */
  static hasTarget(): boolean {
    return AutoBackup.targetDir().length > 0;
  }

  /** 切回应用私有目录（保留已选的公共目录 URI，便于再切回来） */
  static async useSandbox(): Promise<void> {
    AutoBackup.mode = MODE_SANDBOX;
    await AutoBackup.flush();
  }

  /** 切到已授权的公共目录；未选过目录时返回 false */
  static async useExternal(): Promise<boolean> {
    if (AutoBackup.extUri.length === 0) {
      return false;
    }
    AutoBackup.mode = MODE_EXTERNAL;
    AutoBackup.extDir = AutoBackup.resolveDir(AutoBackup.extUri, AutoBackup.ioKind);
    await AutoBackup.flush();
    return true;
  }

  /**
   * 让用户挑一个文件夹作为备份目的地：选目录 → 申请持久化授权 → 探针写入验证。
   * 返回 '' 表示用户取消；抛异常表示授权或写入不可用（由调用方提示原因）。
   */
  static async chooseFolder(ctx: common.Context): Promise<string> {
    const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    opts.selectMode = picker.DocumentSelectMode.FOLDER;
    opts.maxSelectNumber = 1;
    const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
    const uris: string[] = await docPicker.select(opts);
    if (uris.length === 0) {
      return '';
    }
    const uri: string = AutoBackup.trimSlash(uris[0]);
    await AutoBackup.persistUri(uri);
    const probe: ProbeResult = AutoBackup.probeAny(uri);
    if (probe.kind.length === 0) {
      throw new Error(probe.error);
    }
    const old = AutoBackup.extUri;
    AutoBackup.extUri = uri;
    AutoBackup.ioKind = probe.kind;
    AutoBackup.extDir = probe.dir;
    if (old !== uri) {
      // 换了目录，旧的索引不再对应任何文件，直接丢掉避免列表串味
      AutoBackup.index = [];
    }
    AutoBackup.mode = MODE_EXTERNAL;
    await AutoBackup.flush();
    hilog.info(DOMAIN, TAG, 'backup folder ready: %{public}s (io=%{public}s)', probe.dir, probe.kind);
    return uri;
  }

  /** 重新检测当前目录是否可写（换了系统权限、或迁移后自检用），返回空串表示可写 */
  static async retest(): Promise<string> {
    if (AutoBackup.extUri.length === 0) {
      return AutoBackup.res($r('app.string.folder_not_selected'));
    }
    try {
      await AutoBackup.activate(AutoBackup.extUri);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'activate on retest failed: %{public}s', AutoBackup.errText(e as Error));
    }
    const probe: ProbeResult = AutoBackup.probeAny(AutoBackup.extUri);
    if (probe.kind.length === 0) {
      return probe.error;
    }
    AutoBackup.ioKind = probe.kind;
    AutoBackup.extDir = probe.dir;
    await AutoBackup.flush();
    return '';
  }

  /** 放弃当前公共目录：撤销持久化授权并回到私有目录 */
  static async forgetFolder(): Promise<void> {
    const uri = AutoBackup.extUri;
    if (uri.length > 0) {
      try {
        await fileShare.revokePermission(AutoBackup.policy(uri, MODE_READ | MODE_WRITE | MODE_CREATE | MODE_DELETE));
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'revoke failed: %{public}s', AutoBackup.errText(e as Error));
      }
    }
    AutoBackup.extUri = '';
    AutoBackup.extDir = '';
    AutoBackup.ioKind = '';
    AutoBackup.mode = MODE_SANDBOX;
    AutoBackup.index = [];
    await AutoBackup.flush();
  }

  /** 组一条授权策略（fileShare 要求传数组） */
  private static policy(uri: string, mode: number): fileShare.PolicyInfo[] {
    const one: fileShare.PolicyInfo = {
      uri: uri,
      operationMode: mode,
    };
    const list: fileShare.PolicyInfo[] = [one];
    return list;
  }

  private static async persistUri(uri: string): Promise<void> {
    // 先要最宽的权限（含新建/删除子文件），系统不认这些位时退回只读写。
    try {
      await fileShare.persistPermission(AutoBackup.policy(uri, MODE_READ | MODE_WRITE | MODE_CREATE | MODE_DELETE));
      hilog.info(DOMAIN, TAG, 'persistPermission ok (rw+create+delete)');
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'persistPermission wide failed: %{public}s', AutoBackup.errText(e as Error));
      await fileShare.persistPermission(AutoBackup.policy(uri, MODE_READ | MODE_WRITE));
      hilog.info(DOMAIN, TAG, 'persistPermission ok (rw only)');
    }
    await AutoBackup.activate(uri);
    try {
      const r: boolean[] = await fileShare.checkPersistentPermission(AutoBackup.policy(uri, MODE_READ | MODE_WRITE));
      hilog.info(DOMAIN, TAG, 'persisted=%{public}s', r.length > 0 && r[0] === true ? 'true' : 'false');
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'checkPersistentPermission failed: %{public}s', AutoBackup.errText(e as Error));
    }
  }

  /** 激活已持久化的授权（应用重启后必须做一次，否则权限处于「已记录未启用」状态） */
  private static async activate(uri: string): Promise<void> {
    try {
      await fileShare.activatePermission(AutoBackup.policy(uri, MODE_READ | MODE_WRITE | MODE_CREATE | MODE_DELETE));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'activate wide failed: %{public}s', AutoBackup.errText(e as Error));
      await fileShare.activatePermission(AutoBackup.policy(uri, MODE_READ | MODE_WRITE));
    }
  }

  /** 启动时把上次选的目录授权重新激活；失败只记日志，不阻塞启动 */
  static async reactivate(): Promise<void> {
    if (AutoBackup.extUri.length === 0) {
      return;
    }
    try {
      await AutoBackup.activate(AutoBackup.extUri);
      hilog.info(DOMAIN, TAG, 'permission re-activated for %{public}s', AutoBackup.extUri);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 're-activate failed: %{public}s', AutoBackup.errText(e as Error));
    }
  }

  /**
   * 探针：真正写一个文件再删掉，确认目录可写。
   * 路径形式优先（官方推荐），不行再退回 URI 形式；两者都失败才判定不可写。
   * 删除失败不算不可写——写都写进去了，说明权限是够的，只是删不掉而已。
   */
  private static probeAny(uri: string): ProbeResult {
    const dir = AutoBackup.resolveDir(uri, IO_PATH);
    const acc: string[] = [];
    if (dir.length > 0 && dir !== uri) {
      try {
        AutoBackup.probeAt(dir);
        return { kind: IO_PATH, dir: dir, error: '' };
      } catch (e) {
        acc.push(`路径方式（${dir}）${AutoBackup.errText(e as Error)}`);
      }
    }
    try {
      AutoBackup.probeAt(uri);
      return { kind: IO_URI, dir: uri, error: '' };
    } catch (e) {
      acc.push(`URI 方式 ${AutoBackup.errText(e as Error)}`);
    }
    return {
      kind: '', dir: '',
      error: AutoBackup.res($r('app.string.folder_not_writable')).replace('%s', acc.join('; ')),
    };
  }

  private static probeAt(dir: string): void {
    const name = `aegis-probe-${Date.now()}.json`;
    const full = `${dir}/${name}`;
    const f = fileIo.openSync(full, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(f.fd, '{}');
    } finally {
      fileIo.closeSync(f);
    }
    try {
      fileIo.unlinkSync(full);
    } catch (e) {
      // 删不掉不影响「可写」的结论，留个日志；这个文件名不在 isOwnName 白名单里，不会被误当快照
      hilog.warn(DOMAIN, TAG, 'probe cleanup failed: %{public}s', AutoBackup.errText(e as Error));
    }
  }

  /** 目的地路径：沙箱本地路径，或公共目录的真实路径 / URI（看探针结论） */
  private static targetDir(): string {
    if (AutoBackup.mode === MODE_EXTERNAL) {
      if (AutoBackup.extDir.length > 0) {
        return AutoBackup.extDir;
      }
      return AutoBackup.resolveDir(AutoBackup.extUri, AutoBackup.ioKind);
    }
    return AutoBackup.sandboxDir;
  }

  static dirPath(): string {
    return AutoBackup.targetDir();
  }

  /** 目的地的人类可读名（设置页显示） */
  static dirLabel(): string {
    if (AutoBackup.mode === MODE_EXTERNAL && AutoBackup.extUri.length > 0) {
      const src = AutoBackup.extDir.length > 0 ? AutoBackup.extDir : AutoBackup.extUri;
      const parts = src.split('/');
      const tail = parts.length > 0 ? parts[parts.length - 1] : src;
      return tail.length > 0 ? tail : AutoBackup.res($r('app.string.chosen_folder'));
    }
    return AutoBackup.res($r('app.string.private_dir'));
  }

  // ---------- 保留份数 / 备份密码 ----------

  static keepCount(): number {
    return AutoBackup.keep;
  }

  static async setKeep(n: number): Promise<void> {
    AutoBackup.keep = AutoBackup.normKeep(n);
    await AutoBackup.flush();
    AutoBackup.prune();
  }

  /** 当前版本策略 */
  static namingMode(): string {
    return AutoBackup.naming;
  }

  /**
   * 切换版本策略。
   * 只影响之后怎么写新快照，不会动已有文件——从「固定名」切回「时间戳」时，
   * 那份 aegis-backup.json 仍留在列表里可以另存或清空，不会悄悄消失。
   */
  static async setNaming(mode: string): Promise<void> {
    AutoBackup.naming = mode === NAMING_SINGLE ? NAMING_SINGLE : NAMING_TIMESTAMP;
    await AutoBackup.flush();
    AutoBackup.prune();
  }

  static password(): string {
    return AutoBackup.pw;
  }

  static async setPassword(p: string): Promise<void> {
    AutoBackup.pw = p;
    await AutoBackup.flush();
  }

  static lastAt(): number {
    return AutoBackup.last;
  }

  static markDone(t: number, hash: string): void {
    AutoBackup.last = t;
    AutoBackup.lastHash = hash;
    AutoBackup.flush();
  }

  /** 内容指纹：用于「库没变就不重复备份」的判重 */
  static contentHash(text: string): string {
    let h = 5381;
    for (let i = 0; i < text.length; i++) {
      h = ((h << 5) + h + text.charCodeAt(i)) | 0;
    }
    return `${text.length}-${h}`;
  }

  /** 与上次成功备份的内容相比是否有变化 */
  static isNewContent(hash: string): boolean {
    return AutoBackup.lastHash !== hash;
  }

  // ---------- 时间与文案 ----------

  private static pad(n: number): string {
    return n < 10 ? `0${n}` : `${n}`;
  }

  static formatTime(ms: number): string {
    if (ms <= 0) {
      return AutoBackup.res($r('app.string.never'));
    }
    const d = new Date(ms);
    return `${d.getFullYear()}-${AutoBackup.pad(d.getMonth() + 1)}-${AutoBackup.pad(d.getDate())} ` +
      `${AutoBackup.pad(d.getHours())}:${AutoBackup.pad(d.getMinutes())}`;
  }

  static statusText(): string {
    if (!AutoBackup.on) {
      return AutoBackup.res($r('app.string.auto_off'));
    }
    const tail = AutoBackup.last === 0 ? AutoBackup.res($r('app.string.not_backed_up'))
      : AutoBackup.res($r('app.string.last_backup_at')).replace('%s', AutoBackup.formatTime(AutoBackup.last));
    if (AutoBackup.rm === null) {
      return tail;
    }
    try {
      return AutoBackup.rm.getStringSync($r('app.string.auto_status').id, AutoBackup.dirLabel(), tail);
    } catch (e) {
      return tail;
    }
  }

  // ---------- 快照读写 ----------

  /** 写入一份快照，返回文件名 */
  static async writeSnapshot(text: string): Promise<string> {
    const dir = AutoBackup.targetDir();
    if (dir.length === 0) {
      throw new Error(AutoBackup.res($r('app.string.no_backup_dir')));
    }
    const d = new Date();
    // 时间戳策略：每次一份新文件（滚动保留 N 份）；固定名策略：永远写同一个文件，直接覆盖
    const name = AutoBackup.naming === NAMING_SINGLE ? FIXED_NAME :
      `aegis-${d.getFullYear()}${AutoBackup.pad(d.getMonth() + 1)}${AutoBackup.pad(d.getDate())}-` +
      `${AutoBackup.pad(d.getHours())}${AutoBackup.pad(d.getMinutes())}${AutoBackup.pad(d.getSeconds())}.json`;
    const p = `${dir}/${name}`;
    try {
      const file = fileIo.openSync(p, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, text);
      } finally {
        fileIo.closeSync(file);
      }
    } catch (e) {
      throw new Error(AutoBackup.res($r('app.string.write_dir_failed'))
        .replace('%s', AutoBackup.dirLabel()).replace('%s', AutoBackup.errText(e as Error)));
    }
    AutoBackup.addIndex(name);
    await AutoBackup.flush();
    hilog.info(DOMAIN, TAG, 'snapshot written: %{public}s (%{public}d chars)', name, text.length);
    return name;
  }

  /** 从文件名解析时间：aegis-YYYYMMDD-HHmmss.json */
  private static parseNameTime(name: string): number {
    if (!AutoBackup.isOwnName(name) || name === FIXED_NAME) {
      return 0;
    }
    const y = Number(name.substring(6, 10));
    const mo = Number(name.substring(10, 12)) - 1;
    const d = Number(name.substring(12, 14));
    const h = Number(name.substring(15, 17));
    const mi = Number(name.substring(17, 19));
    const se = Number(name.substring(19, 21));
    if (isNaN(y) || isNaN(mo) || isNaN(d) || isNaN(h) || isNaN(mi) || isNaN(se)) {
      return 0;
    }
    return new Date(y, mo, d, h, mi, se).getTime();
  }

  /**
   * 严格判定「这个名字是不是本应用写的快照」：恰好 aegis-YYYYMMDD-HHmmss.json 共 26 字符。
   *
   * 这条白名单是安全底线：备份可能落在用户自选的公共目录里，那里也许躺着用户自己的
   * Aegis 导出文件。滚动清理（prune）与清空只能动本应用生成的文件，否则会误删用户资料。
   */
  static isOwnName(name: string): boolean {
    // 固定名策略下只有一个文件，同样算「本应用写的」，但仍必须是精确的这个名字
    if (name === FIXED_NAME) {
      return true;
    }
    if (name.length !== 26) {
      return false;
    }
    if (!name.startsWith('aegis-') || !name.endsWith('.json')) {
      return false;
    }
    if (name.charAt(14) !== '-') {
      return false;
    }
    for (let i = 6; i < 14; i++) {
      const c = name.charCodeAt(i);
      if (c < 48 || c > 57) {
        return false;
      }
    }
    for (let i = 15; i < 21; i++) {
      const c = name.charCodeAt(i);
      if (c < 48 || c > 57) {
        return false;
      }
    }
    return true;
  }

  /** 按时间倒序列出快照。公共目录若不支持 listFile，回退到自维护清单。 */
  static listSnapshots(): SnapshotInfo[] {
    const dir = AutoBackup.targetDir();
    const out: SnapshotInfo[] = [];
    if (dir.length === 0) {
      return out;
    }
    let names: string[] = [];
    try {
      names = fileIo.listFileSync(dir);
    } catch (e) {
      names = [];
      hilog.info(DOMAIN, TAG, 'listFile unavailable, fallback to index: %{public}s', AutoBackup.errText(e as Error));
    }
    for (const n of AutoBackup.index) {
      if (!names.includes(n)) {
        names.push(n);
      }
    }
    const snaps: SnapshotInfo[] = [];
    for (const n of names) {
      // 只认本应用自己的文件名，公共目录里用户的其他 json 一律不碰
      if (!AutoBackup.isOwnName(n)) {
        continue;
      }
      let size = 0;
      let mtime = 0;
      try {
        const st = fileIo.statSync(`${dir}/${n}`);
        size = st.size;
        mtime = st.mtime * 1000;
      } catch (e) {
        // 索引里有但文件已被外部删除：从索引剔除，不计入列表
        AutoBackup.dropIndex(n);
        continue;
      }
      // 固定名文件的文件名不含时间，退回用文件修改时间显示
      const fromName = AutoBackup.parseNameTime(n);
      snaps.push({ name: n, size: size, ts: fromName > 0 ? fromName : mtime });
    }
    snaps.sort((a: SnapshotInfo, b: SnapshotInfo): number => b.name < a.name ? -1 : (b.name > a.name ? 1 : 0));
    for (const s of snaps) {
      out.push(s);
    }
    return out;
  }

  /** 只保留最近 keep 份 */
  static prune(): void {
    // 固定名策略下永远只有一份，不存在「滚动保留」，也不去动历史时间戳文件
    if (AutoBackup.naming === NAMING_SINGLE) {
      return;
    }
    const list = AutoBackup.listSnapshots();
    const dir = AutoBackup.targetDir();
    for (let i = AutoBackup.keep; i < list.length; i++) {
      try {
        fileIo.unlinkSync(`${dir}/${list[i].name}`);
        AutoBackup.dropIndex(list[i].name);
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'unlink failed: %{public}s', AutoBackup.errText(e as Error));
      }
    }
  }

  /** 清空全部快照，返回删除条数 */
  static clearAll(): number {
    const list = AutoBackup.listSnapshots();
    const dir = AutoBackup.targetDir();
    let n = 0;
    for (const s of list) {
      try {
        fileIo.unlinkSync(`${dir}/${s.name}`);
        AutoBackup.dropIndex(s.name);
        n++;
      } catch (e) {
        // 忽略单项失败
      }
    }
    AutoBackup.flush();
    return n;
  }

  /** 读回快照文本（用于「另存到文件」） */
  static readSnapshot(name: string): string {
    return fileIo.readTextSync(`${AutoBackup.targetDir()}/${name}`);
  }

  static sizeText(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
}
