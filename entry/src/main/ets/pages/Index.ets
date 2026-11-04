// 主页面：VaultStore 驱动的锁屏/导入/列表三态 UI（A+B 阶段）。
// empty   -> 引导导入备份
// locked  -> 输入主密码解锁（也可导入其它备份文件替换）
// unlocked-> 搜索 / 排序(默认|名称|分组) / 实时验证码 / 点击复制 / 条目详情

import { frameworkPrimitives } from '../core/crypto/framework';
import { VaultStore } from '../vault/VaultStore';
import { BioAuth } from '../vault/BioAuth';
import { BatchGroupDialog, batchGroupCtx } from './GroupPickers';
import { pickVaultFile } from '../vault/FileIO';
import { parseOtpauthUri } from '../core/uri/otpauth';
import { isMigrationUri, parseMigrationUri, MigrationResult } from '../core/uri/migration';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { abilityAccessCtrl } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  RandomSource, VaultEntryModel, generateOtp, advanceHotpCounter,
  nowEpochSeconds, entryAccountId, isEncryptedFile, parseVaultFile,
} from '../core/index';
import { pasteboard } from '@kit.BasicServicesKit';
import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { L10n } from '../core/util/L10n';
import { Sp, Rad, H } from '../core/ui/Tokens';

const prims = frameworkPrimitives();
const store = VaultStore.instance();
const randBytes: RandomSource = (len: number): Uint8Array => prims.generateRandomBytes(len);

// 倒计时进入最后几秒时的告警样式：剩余秒数与其上方的验证码一起变红，
// 避免眼睛只盯着小号倒计时、错过「马上要换码」这件事。
const WARN_SECONDS = 5;

interface HotpInfo {
  code: string;
  counter: number;
}

interface CodeInfo {
  code: string;
  remaining: number; // 秒；HOTP 为 0
}

interface DisplayRow {
  kind: number; // 0=分组标题 1=条目
  text: string;
  e: VaultEntryModel | null;
}

@CustomDialog
struct ImportPasswordDialog {
  controller: CustomDialogController;
  @State pw: string = '';
  title: ResourceStr = $r('app.string.pw_prompt');
  hint: ResourceStr = '';
  onConfirm: (pw: string) => void = () => {};

  build() {
    Column({ space: 12 }) {
      Text(this.title)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      if (this.hint !== '') {
        Text(this.hint)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      TextInput({ placeholder: $r('app.string.password'), text: this.pw })
        .type(InputType.Password)
        .width('85%')
        .onChange((v: string) => {
          this.pw = v;
        })
      Row({ space: 16 }) {
        Button($r('app.string.cancel'))
          .onClick(() => {
            this.controller.close();
          })
        Button($r('app.string.ok'))
          .onClick(() => {
            const p = this.pw;
            this.pw = '';
            this.controller.close();
            this.onConfirm(p);
          })
      }
      .margin({ top: 8 })
    }
    .padding(Sp.XL)
    .backgroundColor($r('app.color.page_background'))
  }
}

interface GroupTabRow {
  uuid: string;
  name: string;
  count: number;
}

@Component
struct GroupFilterRow {
  @Prop tabs: GroupTabRow[] = [];
  @Prop sel: string = '';
  onPick: (uuid: string) => void = () => {};

  build() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(
          this.tabs,
          (g: GroupTabRow) => {
            Button(`${g.name} (${g.count})`)
              .fontSize(12)
              .height(30)
              .backgroundColor(this.sel === g.uuid ? $r('app.color.accent') : $r('app.color.card_background'))
              .fontColor(this.sel === g.uuid ? Color.White : $r('app.color.text_secondary'))
              .borderRadius(Rad.PILL)
              .borderWidth(1)
              .borderColor($r('app.color.divider'))
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.onPick(g.uuid);
              })
          },
          (g: GroupTabRow): string => g.uuid
        )
      }
      .padding({ top: 2, bottom: 2 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }
}

@Entry
@Component
struct Index {
  @State status: string = 'empty';
  @State rev: number = -1;
  @State rows: DisplayRow[] = [];
  @State codes: Record<string, CodeInfo> = {};
  @State hotpCodes: Record<string, HotpInfo> = {};
  @State query: string = '';
  @State sortMode: number = 0; // 0 自定义顺序 1 名称 2 分组
  @State busy: boolean = false;
  @State unlockPw: string = '';
  @State unlockError: ResourceStr = '';
  /** ResourceStr 取不到 length，单独用布尔位控制显隐 */
  @State unlockErrOn: boolean = false;
  @State sourceName: string = '';
  @State entryTotal: number = 0;
  @State lastImportError: string = '';
  @State hasBio: boolean = false;
  @State batchMode: boolean = false;
  @State batchSel: string[] = [];
  @State groupFilter: string = '';
  @State groupTabs: GroupTabRow[] = [];

  private timer: number = 0;
  /** 自定义排序落盘防抖（拖动途中 onMove 会连续回调，只在停手后写一次） */
  private orderTimer: number = -1;
  private pendingImportText: string = '';
  private importDialog: CustomDialogController = new CustomDialogController({
    builder: ImportPasswordDialog({
      title: $r('app.string.pw_prompt'),
      hint: '',
      onConfirm: (pw: string): void => {
        this.doImportWithPassword(pw);
      },
    }),
    autoCancel: true,
  });
  private plainDialog: CustomDialogController = new CustomDialogController({
    builder: ImportPasswordDialog({
      title: $r('app.string.set_master_pw'),
      hint: $r('app.string.plain_pw_hint'),
      onConfirm: (pw: string): void => {
        this.doImportWithPassword(pw);
      },
    }),
    autoCancel: true,
  });

  aboutToAppear(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    store.init(prims, randBytes, ctx.filesDir);
    BioAuth.init(ctx.filesDir);
    this.syncFromStore();
    this.consumePendingUri();
    this.timer = setInterval(() => {
      if (store.revision !== this.rev) {
        this.syncFromStore();
      }
      if (store.status === 'unlocked') {
        this.refreshCodes();
      }
    }, 1000) as number;
  }

  aboutToDisappear(): void {
    if (this.timer !== 0) {
      clearInterval(this.timer);
      this.timer = 0;
    }
    if (this.orderTimer >= 0) {
      // 页面走了还没到防抖时间：立刻落盘，别把刚拖好的顺序丢了
      clearTimeout(this.orderTimer);
      this.orderTimer = -1;
      store.save().catch((err: Error) => {
        hilog.warn(0xA6E1, 'AegisIndex', 'flush order on exit failed: %{public}s', err.message);
      });
    }
  }

  onPageShow(): void {
    this.consumePendingUri();
    // 从设置页（启用/关闭生物）返回时立即同步生物槽状态
    this.hasBio = BioAuth.hasSlot();
    if (store.revision !== this.rev) {
      this.syncFromStore();
    }
  }

  private syncFromStore(): void {
    this.rev = store.revision;
    this.status = store.status;
    this.sourceName = store.fileName;
    this.entryTotal = store.entryCount();
    this.hasBio = BioAuth.hasSlot();
    this.buildTabs();
    this.buildRows();
    if (store.status === 'unlocked') {
      this.refreshCodes();
    } else {
      this.codes = {};
      this.hotpCodes = {};
    }
  }

  // ---------- 列表 ----------
  private filteredEntries(): VaultEntryModel[] {
    const c = store.content;
    if (c === null) {
      return [];
    }
    let list = c.entries.slice();
    if (this.groupFilter === '__none__') {
      list = list.filter((e: VaultEntryModel): boolean => e.groups.length === 0);
    } else if (this.groupFilter.length > 0) {
      list = list.filter((e: VaultEntryModel): boolean => e.groups.includes(this.groupFilter));
    }
    const q = this.query.trim().toLowerCase();
    if (q.length > 0) {
      list = list.filter((e: VaultEntryModel): boolean => {
        return e.name.toLowerCase().includes(q) || e.issuer.toLowerCase().includes(q);
      });
    }
    if (this.sortMode === 1) {
      list.sort((a: VaultEntryModel, b: VaultEntryModel): number => {
        return entryAccountId(a).localeCompare(entryAccountId(b));
      });
    }
    return list;
  }

  private buildTabs(): void {
    const tabs: GroupTabRow[] = [];
    const all: GroupTabRow = { uuid: '', name: L10n.of($r('app.string.all')), count: store.entryCount() };
    tabs.push(all);
    const un = store.ungroupedCount();
    const t2: GroupTabRow = { uuid: '__none__', name: L10n.of($r('app.string.ungrouped')), count: un };
    tabs.push(t2);
    for (const g of store.listGroups()) {
      const t: GroupTabRow = { uuid: g.uuid, name: g.name, count: store.groupUsage(g.uuid) };
      tabs.push(t);
    }
    this.groupTabs = tabs;
  }

  private buildRows(): void {
    const rows: DisplayRow[] = [];
    const list = this.filteredEntries();
    if (this.sortMode === 2 && store.content !== null) {
      const groups = store.content.groups;
      for (const g of groups) {
        const members = list.filter((e: VaultEntryModel): boolean => e.groups.includes(g.uuid));
        if (members.length === 0) {
          continue;
        }
        const header: DisplayRow = { kind: 0, text: g.name, e: null };
        rows.push(header);
        for (const e of members) {
          const row: DisplayRow = { kind: 1, text: '', e };
          rows.push(row);
        }
      }
      const un = list.filter((e: VaultEntryModel): boolean => e.groups.length === 0);
      if (un.length > 0) {
        const header: DisplayRow = { kind: 0, text: L10n.of($r('app.string.ungrouped')), e: null };
        rows.push(header);
        for (const e of un) {
          const row: DisplayRow = { kind: 1, text: '', e };
          rows.push(row);
        }
      }
    } else {
      for (const e of list) {
        const row: DisplayRow = { kind: 1, text: '', e };
        rows.push(row);
      }
    }
    this.rows = rows;
  }

  private async refreshCodes(): Promise<void> {
    const c = store.content;
    if (c === null) {
      return;
    }
    const now = nowEpochSeconds();
    const map: Record<string, CodeInfo> = {};
    for (const e of c.entries) {
      try {
        if (e.type === 'hotp') {
          continue; // HOTP 点击时生成并递增
        }
        const out = await generateOtp(prims, e, now);
        const remaining = out.period > 0 ? out.period - (now % out.period) : 0;
        map[e.uuid] = { code: out.code, remaining };
      } catch (err) {
        // 单条失败不影响整体
      }
    }
    this.codes = map;
  }

  private async onRowTap(e: VaultEntryModel): Promise<void> {
    if (e.type === 'hotp') {
      try {
        const used = e.info.counter;
        const out = await generateOtp(prims, e);
        advanceHotpCounter(e.info);
        await store.save();
        // 显示"生成此码所用的 counter"——与码同源于 @State，保证一起刷新
        const next: Record<string, HotpInfo> = {};
        for (const k of Object.keys(this.hotpCodes)) {
          next[k] = this.hotpCodes[k];
        }
        const hi: HotpInfo = { code: out.code, counter: used };
        next[e.uuid] = hi;
        this.hotpCodes = next;
        this.copyCode(out.code);
      } catch (err) {
        this.setUnlockError($r('app.string.hotp_generate_failed'));
      }
      return;
    }
    const info = this.codes[e.uuid];
    if (info !== undefined) {
      this.copyCode(info.code);
    }
  }
  // ---------- 自定义模式（长按条目进入：可拖动排序，也可勾选后批量操作） ----------
  /**
   * 长按任意条目进入自定义模式：
   *  · 排序方式强制回到「自定义」——只有数组顺序才允许拖动；
   *  · 清掉搜索词与分组筛选，保证列表下标与 content.entries 一一对应（否则拖出来的顺序是错的）；
   *  · 不预选长按的那一条：进入这个模式的第一诉求是排序，勾选交给点按。
   */
  private enterBatchMode(e: VaultEntryModel): void {
    this.batchMode = true;
    this.batchSel = [];
    this.query = '';
    this.groupFilter = '';
    this.sortMode = 0;
    this.buildTabs();
    this.buildRows();
  }

  private exitBatchMode(): void {
    this.batchMode = false;
    this.batchSel = [];
  }

  private toggleSel(uuid: string): void {
    if (this.batchSel.includes(uuid)) {
      this.batchSel = this.batchSel.filter((u: string): boolean => u !== uuid);
    } else {
      const next = this.batchSel.slice();
      next.push(uuid);
      this.batchSel = next;
    }
  }

  // 控制器字段级构造一次：builder 里回调读取 batchGroupCtx 当前值
  private batchCtrl: CustomDialogController = new CustomDialogController({
    builder: BatchGroupDialog({
      onConfirmPick: (guuids: string[]): void => {
        const sel = batchGroupCtx.sel.slice();
        const addMode = batchGroupCtx.addMode;
        const n = store.applyGroupsBulk(sel, guuids, addMode);
        this.persistGroupChange(addMode ? $r('app.string.grp_added', n) : $r('app.string.grp_removed', n));
      },
    }),
    autoCancel: true,
  });

  private openBatchDialog(addMode: boolean): void {
    if (this.batchSel.length === 0) {
      promptAction.showToast({ message: $r('app.string.select_entries_first'), duration: 1500 });
      return;
    }
    // 打开前写入动态入参（控制器已固化 builder，只能经 ctx 传参）
    batchGroupCtx.sel = this.batchSel.slice();
    batchGroupCtx.addMode = addMode;
    this.batchCtrl.open();
  }

  private async persistGroupChange(toast: ResourceStr): Promise<void> {
    try {
      await store.save();
      promptAction.showToast({ message: toast, duration: 1800 });
    } catch (err) {
      promptAction.showToast({ message: $r('app.string.save_failed', (err as Error).message), duration: 2500 });
    }
    this.exitBatchMode();
    this.buildTabs();
    this.buildRows();
  }

  private copyCode(code: string): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
    pasteboard.getSystemPasteboard().setData(data).then(() => {
      promptAction.showToast({ message: $r('app.string.copied_code', code), duration: 1500 });
    });
  }

  // ---------- 关键词徽标（不下载图标，用首字符 + 固定配色标识服务） ----------

  private monogramSeed(e: VaultEntryModel): string {
    const s = e.issuer.trim().length > 0 ? e.issuer.trim() : e.name.trim();
    return s.length > 0 ? s : '?';
  }

  private monogramText(e: VaultEntryModel): string {
    const s = this.monogramSeed(e);
    return s.substring(0, 1).toUpperCase();
  }

  /** 同一 issuer 恒定同一颜色（简单字符串 hash 取模），跨会话稳定，无需存储 */
  private monogramColor(e: VaultEntryModel): string {
    const palette: string[] = ['#3E6FD9', '#00897B', '#C2185B', '#6A4BB5',
      '#B26A00', '#2E7D32', '#0277BD', '#5D4037'];
    const s = this.monogramSeed(e);
    let h = 7;
    for (let i = 0; i < s.length; i++) {
      h = (h * 31 + s.charCodeAt(i)) | 0;
    }
    const idx = Math.abs(h) % palette.length;
    return palette[idx];
  }

  /**
   * 条目副标题：`类型 · 位数 [· 分组]`。
   *
   * 原先这段直接写在 @Builder 里，同一行调了两次 groupNamesOf——而它内部是
   * findEntry(O(n)) + 每个分组一次 findGroup，等于每行每帧做两遍全表查找。
   * @Builder 内不允许声明局部变量，所以整串拼装收到这里，只查一次。
   */
  /** 行的点击分流：自定义模式下勾选，否则进详情。两处外壳共用 */
  private onRowClick(e: VaultEntryModel): void {
    if (this.batchMode) {
      this.toggleSel(e.uuid);
    } else {
      this.onRowTap(e);
    }
  }

  private metaLine(e: VaultEntryModel): string {
    const groups = store.groupNamesOf(e.uuid);
    let s = e.type.toUpperCase() + ' \u00b7 ' + String(e.info.digits);
    if (groups.length > 0) {
      s += ' \u00b7 ' + groups;
    }
    return s;
  }

  // ---------- 自定义排序（拖拽） ----------

  /**
   * 拖动只在「自定义模式」里开放：此时列表是纯条目、没有搜索/分组筛选，
   * 下标与 content.entries 一一对应，拖出来的顺序才是用户想表达的顺序。
   * 普通浏览态（没进自定义模式）不挂 onMove，避免误拖改顺序。
   */
  private canReorder(): boolean {
    return this.batchMode && this.sortMode === 0
      && this.query.trim().length === 0 && this.groupFilter.length === 0;
  }

  private rowKey(row: DisplayRow): string {
    return row.e === null ? `h-${row.text}` : `e-${row.e.uuid}`;
  }

  private onRowsMove(from: number, to: number): void {
    if (!this.canReorder()) {
      this.buildRows();
      return;
    }
    if (!store.moveEntryTo(from, to)) {
      return;
    }
    // 先改内存让界面跟手，停手 600ms 后再落盘（途中 onMove 会连续回调）
    this.buildRows();
    if (this.orderTimer >= 0) {
      clearTimeout(this.orderTimer);
    }
    this.orderTimer = setTimeout((): void => {
      this.orderTimer = -1;
      store.save().catch((err: Error) => {
        hilog.warn(0xA6E1, 'AegisIndex', 'save order failed: %{public}s', err.message);
      });
    }, 600);
  }

  // ---------- 批量操作 ----------

  private visibleUuids(): string[] {
    const out: string[] = [];
    for (const row of this.rows) {
      if (row.e !== null) {
        out.push(row.e.uuid);
      }
    }
    return out;
  }

  private toggleSelectAll(): void {
    const all = this.visibleUuids();
    if (this.batchSel.length >= all.length) {
      this.batchSel = [];
      return;
    }
    this.batchSel = all;
  }

  private async deleteSelected(): Promise<void> {
    const n = this.batchSel.length;
    if (n === 0) {
      promptAction.showToast({ message: $r('app.string.select_to_delete'), duration: 1500 });
      return;
    }
    try {
      const r = await promptAction.showDialog({
        title: $r('app.string.delete_entry'),
        message: $r('app.string.delete_selected_q', n),
        buttons: [
          { text: $r('app.string.cancel'), color: '#8A8A8A' },
          { text: $r('app.string.delete'), color: '#D32F2F' },
        ],
      });
      if (r.index !== 1) {
        return;
      }
      const removed = store.removeEntries(this.batchSel.slice());
      await store.save();
      this.exitBatchMode();
      this.entryTotal = store.entryCount();
      this.buildTabs();
      this.buildRows();
      await this.refreshCodes();
      promptAction.showToast({ message: $r('app.string.deleted_n', removed), duration: 1800 });
    } catch (err) {
      promptAction.showToast({ message: $r('app.string.delete_failed', (err as Error).message), duration: 2500 });
    }
  }

  // ---------- 导入 / 解锁 ----------
  async onImportClick(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const text = await pickVaultFile();
      const file = parseVaultFile(text, randBytes);
      this.pendingImportText = text;
      if (isEncryptedFile(file)) {
        this.importDialog.open();
      } else {
        this.plainDialog.open();
      }
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.import_failed', (e as Error).message), duration: 2500 });
    } finally {
      this.busy = false;
    }
  }

  private async doImportWithPassword(pw: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.clearUnlockError();
    try {
      await store.importFromText(this.pendingImportText, pw, '加密备份');
      this.pendingImportText = '';
      // 重新导入会更换 masterKey -> 旧生物槽必然失配，自动清除并提示重新启用
      if (BioAuth.hasSlot()) {
        const mk = store.masterKey;
        if (mk !== null && await BioAuth.isStale(mk)) {
          await BioAuth.remove();
          promptAction.showToast({ message: $r('app.string.bio_slot_cleared'), duration: 3000 });
        }
      }
    } catch (e) {
      const err = e as Error;
      hilog.error(0x0000, 'AegisImport', 'import failed: %{public}s | %{public}s', err.name, err.message);
      const detail = `${err.name}: ${err.message}`;
      this.lastImportError = detail;
      promptAction.showToast({ message: $r('app.string.decrypt_failed', detail), duration: 4000 });
    } finally {
      this.busy = false;
    }
  }

  private setUnlockError(v: ResourceStr): void {
    this.unlockError = v;
    this.unlockErrOn = true;
  }

  private clearUnlockError(): void {
    this.unlockError = '';
    this.unlockErrOn = false;
  }

  private async onUnlock(): Promise<void> {
    if (this.busy || this.unlockPw.length === 0) {
      return;
    }
    this.busy = true;
    this.clearUnlockError();
    try {
      await store.unlock(this.unlockPw);
      this.unlockPw = '';
    } catch (e) {
      const err = e as Error;
      hilog.error(0x0000, 'AegisUnlock', 'unlock() failed: %{public}s | %{public}s | pwlen=%{public}d',
        err.name, err.message, this.unlockPw.length);
      this.setUnlockError(err.name === 'AuthError'
        ? $r('app.string.wrong_pw', this.unlockPw.length)
        : $r('app.string.unlock_failed_named', err.name));
      this.unlockPw = '';
    } finally {
      this.busy = false;
    }
  }

  /**
   * 融合解锁（一个按钮 + 一个输入框）：
   *  - 输入框有内容 -> 按密码解锁
   *  - 输入框为空且有生物槽 -> 自动生物阶梯（人脸 ATL3->ATL2，再指纹 ATL3）
   *  - 生物取消/失败 -> 提示改用密码（输入框已在界面上）
   */
  private async onUnifiedUnlock(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.clearUnlockError();
    try {
      if (this.unlockPw.length > 0) {
        await store.unlock(this.unlockPw);
        this.unlockPw = '';
        this.consumePendingUri();
      } else if (this.hasBio) {
        const mk = await BioAuth.unlock(2);
        await store.unlockWithMasterKey(mk);
        this.consumePendingUri();
      } else {
        this.setUnlockError($r('app.string.bio_not_enrolled'));
      }
    } catch (e) {
      const err = e as Error;
      if (err.name === 'BioCanceledError') {
        this.clearUnlockError();
      } else if (err.name === 'BioStaleError' || err.name === 'StaleKeyError') {
        this.setUnlockError($r('app.string.bio_stale'));
        // 顺手清掉失效槽，避免每次都撞墙
        if (BioAuth.hasSlot()) {
          BioAuth.remove().then(() => {
            this.hasBio = false;
          });
        }
      } else if (this.unlockPw.length > 0) {
        hilog.error(0x0000, 'AegisUnlock', 'password unlock failed: %{public}s | %{public}s | pwlen=%{public}d',
          err.name, err.message, this.unlockPw.length);
        if (err.name === 'AuthError') {
          this.setUnlockError($r('app.string.wrong_pw', this.unlockPw.length));
        } else {
          this.setUnlockError($r('app.string.unlock_failed_named', err.name));
        }
        this.unlockPw = '';
      } else {
        this.setUnlockError($r('app.string.bio_failed', err.message));
      }
    } finally {
      this.busy = false;
    }
  }

  // ---------- 添加条目入口：扫码 / 手动填写 ----------
  private async onAddClick(): Promise<void> {
    if (store.status !== 'unlocked') {
      promptAction.showToast({ message: $r('app.string.unlock_before_add'), duration: 2000 });
      return;
    }
    const b0: promptAction.Button = { text: $r('app.string.scan_add'), color: '#116288' };
    const b1: promptAction.Button = { text: $r('app.string.manual_add'), color: '#116288' };
    const btns: promptAction.Button[] = [b0, b1];
    const opts: promptAction.ShowDialogOptions = {
      title: $r('app.string.add_entry'),
      message: $r('app.string.add_entry_msg'),
      buttons: btns,
    };
    try {
      const res: promptAction.ShowDialogSuccessResponse = await promptAction.showDialog(opts);
      if (res.index === 0) {
        await this.onScanAdd();
      } else if (res.index === 1) {
        router.pushUrl({ url: 'pages/AddEntry' });
      }
    } catch (e) {
      // 用户关闭对话框
    }
  }

  // ---------- 扫码添加（Scan Kit） ----------
  private async onScanAdd(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (store.status !== 'unlocked') {
      promptAction.showToast({ message: $r('app.string.unlock_before_scan'), duration: 2000 });
      return;
    }
    this.busy = true;
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      // 相机权限动态申请（module.json5 已声明 ohos.permission.CAMERA）
      const atManager = abilityAccessCtrl.createAtManager();
      const permRes = await atManager.requestPermissionsFromUser(ctx, ['ohos.permission.CAMERA']);
      const granted = permRes.authResults.length > 0 && permRes.authResults[0] === 0;
      if (!granted) {
        promptAction.showToast({ message: $r('app.string.camera_denied'), duration: 2200 });
        return;
      }
      // 系统扫码 UI（Scan Kit 默认界面）
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
      };
      let scanned = '';
      try {
        const result = await scanBarcode.startScanForResult(ctx, options);
        scanned = result.originalValue;
      } catch (e) {
        const err = e as BusinessError;
        if (err.code === 1000500002) {
          return; // SCAN_SERVICE_CANCELED：用户取消
        }
        promptAction.showToast({ message: $r('app.string.scan_failed', err.message ?? String(err.code)), duration: 2500 });
        return;
      }
      this.addFromUri(scanned);
    } finally {
      this.busy = false;
    }
  }

  /** 深链消费：EntryAbility 收到 otpauth:// 时存 AppStorage('pendingUri')，解锁态下自动入库 */
  private consumePendingUri(): void {
    const u = AppStorage.get<string>('pendingUri');
    if (u === undefined || u === null || u.length === 0) {
      return;
    }
    if (store.status === 'unlocked') {
      AppStorage.setOrCreate('pendingUri', '');
      this.addFromUri(u);
    } else if (store.status === 'locked') {
      promptAction.showToast({ message: $r('app.string.locked_pending_add'), duration: 2500 });
    } else {
      promptAction.showToast({ message: $r('app.string.no_vault_pending_add'), duration: 2500 });
    }
  }

  private async addFromUri(uri: string): Promise<void> {
    if (isMigrationUri(uri)) {
      await this.addMigration(uri);
      return;
    }
    let entry: VaultEntryModel;
    try {
      entry = parseOtpauthUri(uri, randBytes);
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: $r('app.string.qr_parse_failed', err.message), duration: 2800 });
      return;
    }
    if (!store.addEntry(entry)) {
      promptAction.showToast({ message: $r('app.string.entry_exists'), duration: 2200 });
      return;
    }
    try {
      await store.save();
      const label = entry.issuer.length > 0 ? `${entry.issuer}: ${entry.name}` : entry.name;
      promptAction.showToast({ message: $r('app.string.added_entry', entry.type.toUpperCase(), label), duration: 2200 });
    } catch (err) {
      promptAction.showToast({ message: $r('app.string.write_failed', (err as Error).message), duration: 2500 });
    }
  }

  /** Google Authenticator 迁移链接：一次可入库多条（分批导出需逐批扫描） */
  private async addMigration(uri: string): Promise<void> {
    let res: MigrationResult;
    try {
      res = parseMigrationUri(uri, randBytes);
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.migration_parse_failed', (e as Error).message), duration: 3000 });
      return;
    }
    let added = 0;
    for (const e of res.entries) {
      if (store.addEntry(e)) {
        added++;
      }
    }
    if (added === 0) {
      promptAction.showToast({ message: $r('app.string.batch_all_exist'), duration: 2500 });
      return;
    }
    try {
      await store.save();
      const batchPart = res.batch.length > 0 ? `（${res.batch}）` : '';
      promptAction.showToast({
        message: $r('app.string.migrated_n', added, batchPart, res.entries.length - added),
        duration: 3000,
      });
    } catch (err) {
      promptAction.showToast({ message: $r('app.string.write_failed', (err as Error).message), duration: 2500 });
    }
  }

  // ---------- UI ----------
  @Builder
  ActionChip(label: ResourceStr, primary: boolean, action: () => void) {
    Button(label)
      .fontSize(12)
      .fontWeight(primary ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(primary ? Color.White : $r('app.color.accent'))
      .backgroundColor(primary ? $r('app.color.accent') : $r('app.color.card_background'))
      .height(H.CHIP)
      .padding({ left: Sp.MD, right: Sp.MD })
      .borderRadius(Rad.PILL)
      .borderWidth(1)
      .borderColor($r('app.color.divider'))
      .onClick(() => {
        action();
      })
  }

  @Builder
  SortChip(label: ResourceStr, mode: number) {
    Button(label)
      .fontSize(12)
      .height(H.CHIP_SM)
      .backgroundColor(this.sortMode === mode ? $r('app.color.accent') : $r('app.color.card_background'))
      .fontColor(this.sortMode === mode ? Color.White : $r('app.color.text_secondary'))
      .borderRadius(Rad.PILL)
      .borderWidth(1)
      .borderColor($r('app.color.divider'))
      .margin(0)
      .padding({ left: Sp.MD, right: Sp.MD })
      .onClick(() => {
        this.sortMode = mode;
        this.buildRows();
      })
  }

  @Builder
  EntryRow(e: VaultEntryModel) {
    // 长按的归属只能有一个，所以按排序模式二选一：
    //  · 自定义排序下，长按必须留给列表拖拽（ForEach.onMove）——行上若再挂 LongPressGesture，
    //    它会把长按吃掉，手指按住只有「进入批量」的反馈、条目纹丝不动，拖拽永远起不来；
    //  · 其它排序下（按名称/分组、搜索结果），拖动没有意义，长按照旧用来进批量。
    if (this.canReorder()) {
      this.EntryRowDraggable(e)
    } else {
      this.EntryRowBatchable(e)
    }
  }

  /** 行内内容：批量勾选框 + 关键词徽标 + 名称/账户 + 验证码（两种外壳共用） */
  @Builder
  EntryRowContent(e: VaultEntryModel) {
      if (this.batchMode) {
        Checkbox()
          .select(this.batchSel.includes(e.uuid))
          .selectedColor($r('app.color.accent'))
          .onChange((v: boolean) => {
            if (v !== this.batchSel.includes(e.uuid)) {
              this.toggleSel(e.uuid);
            }
          })
      }
      // 关键词徽标：不下载图标，直接把 issuer/名称的首字符放大成一个色块，
      // 同一服务永远同一个颜色，扫列表时靠颜色 + 首字定位比看小图标快。
      Row() {
        Text(this.monogramText(e))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
      }
      .width(38)
      .height(38)
      .borderRadius(Rad.ROW)
      .backgroundColor(this.monogramColor(e))
      .justifyContent(FlexAlign.Center)

      Column({ space: 2 }) {
        Row({ space: 6 }) {
          if (e.favorite) {
            Text('★')
              .fontSize(14)
              .fontColor($r('app.color.warn_icon'))
          }
          Text(e.issuer.length > 0 ? e.issuer : e.name)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('\u203a')
            .fontSize(18)
            .fontColor($r('app.color.accent'))
        }
        .width('100%')
        if (e.issuer.length > 0) {
          Text(e.name)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
            .opacity(0.72)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Text(this.metaLine(e))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .padding({ top: 4, bottom: 4, right: 6 })
      .onClick(() => {
        if (this.batchMode) {
          this.toggleSel(e.uuid);
        } else {
          const p: Record<string, string> = { 'uuid': e.uuid };
          router.pushUrl({ url: 'pages/EntryDetail', params: p });
        }
      })

      Column({ space: 3 }) {
        if (e.type === 'hotp') {
          if (this.hotpCodes[e.uuid] !== undefined) {
            Text(this.hotpCodes[e.uuid].code)
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.accent'))
              .letterSpacing(2)
            Text(`counter=${this.hotpCodes[e.uuid].counter}`)
              .fontSize(10)
              .fontColor($r('app.color.text_secondary'))
          } else {
            Text($r('app.string.tap_to_generate'))
              .fontSize(15)
              .fontColor($r('app.color.text_secondary'))
          }
        } else if (this.codes[e.uuid] !== undefined) {
          Text(this.codes[e.uuid].code)
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.codes[e.uuid].remaining > 0 && this.codes[e.uuid].remaining <= WARN_SECONDS
              ? $r('app.color.danger') : $r('app.color.accent'))
            .letterSpacing(2)
          if (this.codes[e.uuid].remaining > 0) {
            Text(`${this.codes[e.uuid].remaining}s`)
              .fontSize(11)
              .fontWeight(this.codes[e.uuid].remaining <= WARN_SECONDS ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.codes[e.uuid].remaining <= WARN_SECONDS
                ? $r('app.color.danger') : $r('app.color.text_secondary'))
              .backgroundColor(this.codes[e.uuid].remaining <= WARN_SECONDS
                ? $r('app.color.danger_bg') : Color.Transparent)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(Rad.TAG)
          }
        } else {
          Text('—')
            .fontSize(20)
            .fontColor($r('app.color.text_secondary'))
        }
      }
      .alignItems(HorizontalAlign.End)
      .padding(Sp.XS)
      .onClick(() => {
        if (this.batchMode) {
          this.toggleSel(e.uuid);
        } else {
          this.onRowTap(e);
        }
      })
  }

  /** 可拖拽外壳：不挂长按手势，长按交给列表拖拽 */
  @Builder
  EntryRowDraggable(e: VaultEntryModel) {
    Row({ space: 10 }) {
      this.EntryRowContent(e)
    }
    .width('100%')
    .padding({ left: Sp.LG, right: Sp.LG, top: Sp.MD, bottom: Sp.MD })
    .backgroundColor($r('app.color.card_background'))
    .borderRadius(Rad.ROW)
    .borderWidth(1)
    .borderColor($r('app.color.divider'))
    .onClick(() => {
      this.onRowClick(e);
    })
  }

  /** 长按进批量的外壳（仅在不可拖拽的排序/搜索状态下使用） */
  @Builder
  EntryRowBatchable(e: VaultEntryModel) {
    Row({ space: 10 }) {
      this.EntryRowContent(e)
    }
    .width('100%')
    .padding({ left: Sp.LG, right: Sp.LG, top: Sp.MD, bottom: Sp.MD })
    .backgroundColor($r('app.color.card_background'))
    .borderRadius(Rad.ROW)
    .borderWidth(1)
    .borderColor($r('app.color.divider'))
    .onClick(() => {
      this.onRowClick(e);
    })
    .gesture(
      LongPressGesture({ fingers: 1, duration: 400 })
        .onAction(() => {
          if (!this.batchMode) {
            this.enterBatchMode(e);
          }
        })
    )
  }

  @Builder
  LockedView() {
    Column({ space: 14 }) {
      Column({ space: 6 }) {
        Text('Aegis')
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text(this.hasBio ? $r('app.string.bio_or_pw_1') : $r('app.string.bio_or_pw_2'))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
      }
      .margin({ bottom: 6 })

      Column({ space: 12 }) {
        TextInput({
          placeholder: this.hasBio ? $r('app.string.pw_placeholder_bio') : $r('app.string.pw_placeholder'),
          text: this.unlockPw,
        })
          .type(InputType.Password)
          .width('100%')
          .height(42)
          .onChange((v: string) => {
            this.unlockPw = v;
          })
        if (this.unlockErrOn) {
          Text(this.unlockError)
            .fontSize(13)
            .fontColor($r('app.color.danger'))
            .width('100%')
        }
        Button(this.busy ? $r('app.string.unlocking') : $r('app.string.unlock'))
          .width('100%')
          .height(H.FIELD)
          .backgroundColor($r('app.color.accent'))
          .onClick(() => {
            this.onUnifiedUnlock();
          })
      }
      .padding(Sp.LG)
      .width('88%')
      .backgroundColor($r('app.color.card_background'))
      .borderRadius(Rad.CARD)
      .borderWidth(1)
      .borderColor($r('app.color.divider'))

      Button($r('app.string.import_other_backup'))
        .fontSize(13)
        .backgroundColor($r('app.color.page_background'))
        .fontColor($r('app.color.accent'))
        .onClick(() => {
          this.onImportClick();
        })
    }
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .width('100%')
  }

  @Builder
  EmptyView() {
    Column({ space: 14 }) {
      Column({ space: 8 }) {
        Text($r('app.string.welcome_title'))
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text($r('app.string.welcome_sub'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      Column({ space: 10 }) {
        Text($r('app.string.welcome_1'))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
        Text($r('app.string.welcome_2'))
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
        Text($r('app.string.welcome_3'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
        Button($r('app.string.import_backup'))
          .width('100%')
          .height(H.FIELD)
          .backgroundColor($r('app.color.accent'))
          .margin({ top: 6 })
          .onClick(() => {
            this.onImportClick();
          })
      }
      .padding(Sp.XL)
      .width('88%')
      .backgroundColor($r('app.color.card_background'))
      .borderRadius(Rad.CARD)
      .borderWidth(1)
      .borderColor($r('app.color.divider'))
    }
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .width('100%')
  }

  @Builder
  UnlockedView() {
    Column({ space: 10 }) {
      if (this.batchMode) {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text($r('app.string.edit_mode'))
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.accent'))
            Button($r('app.string.selected_n', this.batchSel.length))
              .fontSize(12)
              .height(30)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.page_background'))
              .borderRadius(Rad.PILL)
              .borderWidth(1)
              .borderColor($r('app.color.divider'))
              .enabled(false)
            Button(this.batchSel.length >= this.visibleUuids().length && this.visibleUuids().length > 0
              ? $r('app.string.deselect_all') : $r('app.string.select_all'))
              .fontSize(12)
              .height(30)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.page_background'))
              .borderRadius(Rad.PILL)
              .borderWidth(1)
              .borderColor($r('app.color.divider'))
              .onClick(() => {
                this.toggleSelectAll();
              })
            Blank()
            Text($r('app.string.done'))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .onClick(() => {
                this.exitBatchMode();
              })
          }
          .width('100%')

          Row({ space: 8 }) {
            Button($r('app.string.add_to_group'))
              .fontSize(13)
              .height(32)
              .backgroundColor($r('app.color.accent'))
              .fontColor(Color.White)
              .borderRadius(Rad.PILL)
              .layoutWeight(1)
              .onClick(() => {
                this.openBatchDialog(true);
              })
            Button($r('app.string.remove_from_group'))
              .fontSize(13)
              .height(32)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.card_background'))
              .borderRadius(Rad.PILL)
              .borderWidth(1)
              .borderColor($r('app.color.accent'))
              .layoutWeight(1)
              .onClick(() => {
                this.openBatchDialog(false);
              })
            Button($r('app.string.delete'))
              .fontSize(13)
              .height(32)
              .fontColor($r('app.color.danger'))
              .backgroundColor($r('app.color.card_background'))
              .borderRadius(Rad.PILL)
              .borderWidth(1)
              .borderColor($r('app.color.danger'))
              .layoutWeight(1)
              .onClick(() => {
                this.deleteSelected();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ top: 8, bottom: 8 })
        .backgroundColor($r('app.color.card_background'))
        .borderRadius(Rad.ROW)
        .borderWidth(1)
        .borderColor($r('app.color.accent'))
        Text($r('app.string.batch_hint'))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      } else {
        Row({ space: 8 }) {
          this.SortChip($r('app.string.sort_custom'), 0)
          this.SortChip($r('app.string.name'), 1)
          this.SortChip($r('app.string.group'), 2)
          Blank()
          Text($r('app.string.n_entries', this.entryTotal))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
      }
      if (!this.batchMode) {
        Row({ space: 8 }) {
          Search({ placeholder: $r('app.string.search_hint'), value: this.query })
            .layoutWeight(1)
            .height(38)
            .backgroundColor($r('app.color.card_background'))
            .onChange((v: string) => {
              this.query = v;
              this.buildRows();
            })
        }
      }
      if (!this.batchMode && this.groupTabs.length > 2) {
        GroupFilterRow({
          tabs: this.groupTabs,
          sel: this.groupFilter,
          onPick: (uuid: string): void => {
            this.groupFilter = uuid;
            this.buildRows();
          },
        })
      }
      List({ space: 8 }) {
        if (this.canReorder()) {
          // 自定义排序：列表是纯条目、下标与 entries 一一对应，直接长按拖动
          ForEach(
            this.rows,
            (row: DisplayRow) => {
              this.RowItem(row)
            },
            (row: DisplayRow): string => this.rowKey(row)
          )
            .onMove((from: number, to: number): void => {
              this.onRowsMove(from, to);
            })
        } else {
          ForEach(
            this.rows,
            (row: DisplayRow) => {
              this.RowItem(row)
            },
            (row: DisplayRow): string => this.rowKey(row)
          )
        }
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  RowItem(row: DisplayRow) {
    ListItem() {
      if (row.kind === 0) {
        Text(row.text)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ left: 6, top: 10, bottom: 2 })
      } else if (row.e !== null) {
        this.EntryRow(row.e)
      }
    }
  }

  @Builder
  Header() {
    Row({ space: 8 }) {
      Text('Aegis')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      if (this.status === 'unlocked') {
        Text(`\u00b7 ${this.sourceName}`)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      } else {
        Blank()
      }
      // 自定义模式下不再在 Header 里塞「已选 / 全选 / 取消」——工具条已经有一整套，
      // 这里只保留常驻入口，避免同一动作出现两个按钮。
      if (this.status === 'unlocked') {
        this.ActionChip($r('app.string.add_plus'), true, (): void => {
          this.onAddClick();
        })
        this.ActionChip($r('app.string.lock'), false, (): void => {
          store.lock();
        })
      }
      if (this.status !== 'empty') {
        this.ActionChip($r('app.string.import'), this.status === 'empty', (): void => {
          this.onImportClick();
        })
      }
      this.ActionChip($r('app.string.settings'), false, (): void => {
        router.pushUrl({ url: 'pages/Settings' });
      })
    }
    .width('100%')
  }

  build() {
    Column({ space: 10 }) {
      this.Header()
      if (this.status === 'empty') {
        this.EmptyView()
      } else if (this.status === 'locked') {
        this.LockedView()
      } else {
        this.UnlockedView()
      }
    }
    .width('100%')
    .height('100%')
    .padding(Sp.LG)
    .backgroundColor($r('app.color.page_background'))
  }
}
