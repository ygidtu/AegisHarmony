// 条目详情页（C 阶段）：查看条目信息、编辑名称/发行方/备注、收藏切换、删除（确认）。
// 改动/删除后调用 VaultStore.save() 重加密落盘。

import { VaultStore } from '../vault/VaultStore';
import { frameworkPrimitives } from '../core/crypto/framework';
import { VaultEntryModel, VaultGroupModel, generateOtp, toHashAlg,
  Algo, OtpType, base32Decode, base32Encode } from '../core/index';
import { router, promptAction } from '@kit.ArkUI';
import { Sp, Rad, H } from '../core/ui/Tokens';
import { L10n } from '../core/util/L10n';
import { TopBar } from '../core/ui/TopBar';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

const store = VaultStore.instance();
const prims = frameworkPrimitives();

const TYPE_KEYS: string[] = ['totp', 'hotp', 'steam', 'motp', 'yandex'];
const ALGO_KEYS: string[] = ['SHA1', 'SHA256', 'SHA512', 'MD5'];

function typeText(t: string): string {
  switch (t) {
    case 'hotp':
      return 'HOTP';
    case 'steam':
      return 'Steam';
    case 'motp':
      return 'MOTP';
    case 'yandex':
      return 'Yandex';
    default:
      return 'TOTP';
  }
}

function asOtpType(s: string): OtpType {
  if (s === 'hotp' || s === 'steam' || s === 'motp' || s === 'yandex') {
    return s;
  }
  return 'totp';
}

function asAlgo(s: string): Algo {
  if (s === 'SHA256' || s === 'SHA512' || s === 'MD5') {
    return s;
  }
  return 'SHA1';
}

@Entry
@Component
struct EntryDetail {
  @State uuid: string = '';
  @State found: boolean = false;
  @State eType: string = '';
  @State digits: number = 6;
  @State period: number = 30;
  @State algo: string = 'SHA1';
  @State counter: number = 0;
  @State groupNames: string = '';
  @State allGroups: VaultGroupModel[] = [];
  @State inGroups: string[] = [];
  @State @Watch('onFieldChange') issuer: string = '';
  @State @Watch('onFieldChange') name: string = '';
  @State @Watch('onFieldChange') note: string = '';
  @State @Watch('onFieldChange') secretText: string = '';
  @State @Watch('onFieldChange') selType: string = 'totp';
  @State @Watch('onFieldChange') selAlgo: string = 'SHA1';
  @State @Watch('onFieldChange') pin: string = '';
  @State favorite: boolean = false;
  @State currentCode: string = '';
  @State dirty: boolean = false;


  aboutToAppear(): void {
    const params = router.getParams() as Record<string, string>;
    if (params !== undefined && params !== null) {
      this.uuid = params['uuid'];
    }
    const e = store.findEntry(this.uuid);
    if (e === null) {
      this.found = false;
      return;
    }
    this.found = true;
    this.eType = e.type;
    this.issuer = e.issuer;
    this.name = e.name;
    this.note = e.note;
    this.favorite = e.favorite;
    this.digits = e.info.digits;
    this.period = e.info.period;
    this.algo = e.info.algo;
    this.counter = e.info.counter;
    this.selType = e.type;
    this.selAlgo = e.info.algo;
    this.secretText = e.info.secretB32;
    this.pin = e.info.pin;
    this.allGroups = store.listGroups();
    this.inGroups = e.groups.slice();
    this.refreshGroupNames();
    this.refreshCode();
  }

  onFieldChange(): void {
    this.dirty = true;
  }

  private refreshGroupNames(): void {
    const names: string[] = [];
    for (const gu of this.inGroups) {
      for (const g of this.allGroups) {
        if (g.uuid === gu) {
          names.push(g.name);
        }
      }
    }
    this.groupNames = names.length > 0 ? names.join(', ') : L10n.of($r('app.string.no_groups'));
  }

  private onToggleGroup(guuid: string): void {
    if (this.inGroups.includes(guuid)) {
      this.inGroups = this.inGroups.filter((u: string): boolean => u !== guuid);
    } else {
      this.inGroups.push(guuid);
    }
    this.refreshGroupNames();
    this.dirty = true;
  }

  private entryRef(): VaultEntryModel | null {
    return store.findEntry(this.uuid);
  }

  private async refreshCode(): Promise<void> {
    const e = this.entryRef();
    if (e === null || e.type === 'hotp') {
      this.currentCode = e !== null && e.type === 'hotp' ? `HOTP counter=${e.info.counter}` : '';
      return;
    }
    try {
      const out = await generateOtp(prims, e);
      this.currentCode = out.code;
    } catch (err) {
      this.currentCode = L10n.of($r('app.string.cannot_generate'));
    }
  }

  private digitOptions(): number[] {
    return this.selType === 'totp' || this.selType === 'hotp' ? [6, 8] : [];
  }

  private periodOptions(): number[] {
    return this.selType === 'totp' ? [30, 60] : [];
  }

  /** 密钥校验：清洗空白/填充符后按 Base32 解码，失败返回 null */
  private secretBytesOrNull(): Uint8Array | null {
    const clean = this.secretText.replace(/\s/g, '').split('=').join('').toUpperCase();
    if (clean.length === 0) {
      return null;
    }
    try {
      const b = base32Decode(clean);
      return b.length > 0 ? b : null;
    } catch (e) {
      return null;
    }
  }

  /** 切换类型时套用该类型的默认参数（与添加页一致） */
  private onTypeChange(t: string): void {
    this.selType = t;
    if (t === 'steam') {
      this.digits = 5;
      this.period = 30;
      this.selAlgo = 'SHA1';
      this.pin = '';
    } else if (t === 'hotp') {
      this.selAlgo = 'SHA1';
      this.pin = '';
    } else if (t === 'motp') {
      this.digits = 6;
      this.period = 10;
      this.selAlgo = 'MD5';
    } else if (t === 'yandex') {
      this.digits = 8;
      this.period = 30;
      this.selAlgo = 'SHA256';
    } else {
      this.digits = 6;
      this.period = 30;
      this.selAlgo = 'SHA1';
      this.pin = '';
    }
    this.dirty = true;
  }

  private async onGenSecret(): Promise<void> {
    try {
      const rand = cryptoFramework.createRandom();
      const blob = rand.generateRandomSync(20);
      this.secretText = base32Encode(blob.data);
      this.dirty = true;
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.random_key_failed'), duration: 2000 });
    }
  }

  /** 写回条目；密钥非法或其他校验失败时返回 false 并提示 */
  private applyEdits(): boolean {
    const e = this.entryRef();
    if (e === null) {
      return false;
    }
    const bytes = this.secretBytesOrNull();
    if (bytes === null) {
      promptAction.showToast({ message: $r('app.string.bad_base32'), duration: 2600 });
      return false;
    }
    if ((this.selType === 'motp' || this.selType === 'yandex') && this.pin.trim().length === 0) {
      promptAction.showToast({ message: $r('app.string.pin_required', typeText(this.selType)), duration: 2400 });
      return false;
    }
    e.issuer = this.issuer;
    e.name = this.name;
    e.note = this.note;
    e.favorite = this.favorite;
    e.groups = this.inGroups.filter((u: string): boolean => store.findGroup(u) !== null);
    e.type = asOtpType(this.selType);
    e.info.secret = bytes;
    e.info.secretB32 = base32Encode(bytes);
    e.info.algo = asAlgo(this.selAlgo);
    e.info.digits = this.digits;
    e.info.period = this.period;
    e.info.counter = this.counter;
    e.info.pin = this.pin.trim();
    return true;
  }

  private async onSave(): Promise<void> {
    if (!this.applyEdits()) {
      return;
    }
    try {
      await store.save();
      this.dirty = false;
      promptAction.showToast({ message: $r('app.string.saved'), duration: 1500 });
      this.refreshCode();
    } catch (err) {
      promptAction.showToast({ message: $r('app.string.detail_save_failed', (err as Error).message), duration: 2500 });
    }
  }

  private async onDelete(): Promise<void> {
    const b0: promptAction.Button = { text: $r('app.string.cancel'), color: '#888888' };
    const b1: promptAction.Button = { text: $r('app.string.delete'), color: '#D32F2F' };
    const btns: promptAction.Button[] = [b0, b1];
    const opts: promptAction.ShowDialogOptions = {
      title: $r('app.string.delete_entry'),
      message: $r('app.string.delete_entry_q', this.issuer.length > 0 ? this.issuer + ': ' + this.name : this.name),
      buttons: btns,
    };
    try {
      const res: promptAction.ShowDialogSuccessResponse = await promptAction.showDialog(opts);
      if (res.index === 1) {
        store.removeEntry(this.uuid);
        await store.save();
        promptAction.showToast({ message: $r('app.string.deleted'), duration: 1500 });
        router.back();
      }
    } catch (err) {
      // 用户关闭对话框
    }
  }

  build() {
    Column({ space: 12 }) {
      TopBar({
        pageTitle: $r('app.string.entry_detail'),
        onBack: (): void => {
          router.back();
        },
      })

      if (!this.found) {
        Text($r('app.string.entry_missing'))
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
          .margin({ top: 40 })
      } else {
        Scroll() {
          Column({ space: 12 }) {
          Column({ space: 10 }) {
            Text(this.currentCode.length > 0 ? this.currentCode : '—')
              .fontSize(34)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.accent'))
              .letterSpacing(3)
            Row() {
              Text($r('app.string.detail_meta', this.eType.toUpperCase(), this.digits, this.algo))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
              Text(this.eType === 'hotp'
                ? $r('app.string.meta_counter', this.counter) : $r('app.string.meta_period', this.period))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            }
            Text($r('app.string.groups_line', this.groupNames))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Button($r('app.string.refresh_code'))
              .fontSize(12)
              .height(28)
              .backgroundColor($r('app.color.page_background'))
              .fontColor($r('app.color.accent'))
              .borderRadius(Rad.PILL)
              .borderWidth(1)
              .borderColor($r('app.color.divider'))
              .onClick(() => {
                this.refreshCode();
              })
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))
          Column({ space: 8 }) {
            Text($r('app.string.secret_section'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .alignSelf(ItemAlign.Start)
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(TYPE_KEYS, (t: string) => {
                Button(typeText(t))
                  .fontSize(13)
                  .height(30)
                  .backgroundColor(this.selType === t
                    ? $r('app.color.accent') : $r('app.color.page_background'))
                  .fontColor(this.selType === t ? Color.White : $r('app.color.text_secondary'))
                  .borderRadius(Rad.PILL)
                  .borderWidth(1)
                  .borderColor($r('app.color.divider'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.onTypeChange(t);
                  })
              }, (t: string): string => t)
            }
            .width('100%')

            Row() {
              Text($r('app.string.current_meta', typeText(this.selType), this.digits, this.selAlgo))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
              Text(this.selType === 'hotp'
                ? $r('app.string.meta_counter', this.counter) : $r('app.string.meta_period', this.period))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            }
            .alignSelf(ItemAlign.Start)

            TextInput({ text: this.secretText, placeholder: $r('app.string.base32_secret') })
              .onChange((v: string) => {
                this.secretText = v;
              })
            Row({ space: 8 }) {
              Button($r('app.string.gen_random_key'))
                .fontSize(12)
                .height(28)
                .backgroundColor($r('app.color.page_background'))
                .fontColor($r('app.color.accent'))
                .borderRadius(Rad.PILL)
                .borderWidth(1)
                .borderColor($r('app.color.divider'))
                .onClick(() => {
                  this.onGenSecret();
                })
              Blank()
            }
            .width('100%')

            if (this.selType !== 'steam' && this.selType !== 'yandex') {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(ALGO_KEYS, (a: string) => {
                  Button(a)
                    .fontSize(12)
                    .height(26)
                    .backgroundColor(this.selAlgo === a
                      ? $r('app.color.accent') : $r('app.color.page_background'))
                    .fontColor(this.selAlgo === a ? Color.White : $r('app.color.text_secondary'))
                    .borderRadius(Rad.ROW)
                    .borderWidth(1)
                    .borderColor($r('app.color.divider'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.selAlgo = a;
                      this.dirty = true;
                    })
                }, (a: string): string => a)
              }
              .width('100%')
            }

            if (this.digitOptions().length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.digitOptions(), (d: number) => {
                  Button($r('app.string.digits_n', d))
                    .fontSize(12)
                    .height(26)
                    .backgroundColor(this.digits === d
                      ? $r('app.color.accent') : $r('app.color.page_background'))
                    .fontColor(this.digits === d ? Color.White : $r('app.color.text_secondary'))
                    .borderRadius(Rad.ROW)
                    .borderWidth(1)
                    .borderColor($r('app.color.divider'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.digits = d;
                      this.dirty = true;
                    })
                }, (d: number): string => String(d))
              }
              .width('100%')
            }

            if (this.periodOptions().length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.periodOptions(), (p: number) => {
                  Button(`${p}s`)
                    .fontSize(12)
                    .height(26)
                    .backgroundColor(this.period === p
                      ? $r('app.color.accent') : $r('app.color.page_background'))
                    .fontColor(this.period === p ? Color.White : $r('app.color.text_secondary'))
                    .borderRadius(Rad.ROW)
                    .borderWidth(1)
                    .borderColor($r('app.color.divider'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.period = p;
                      this.dirty = true;
                    })
                }, (p: number): string => String(p))
              }
              .width('100%')
            }

            if (this.selType === 'hotp') {
              Text($r('app.string.counter'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .alignSelf(ItemAlign.Start)
              TextInput({ text: `${this.counter}`, placeholder: '0' })
                .type(InputType.Number)
                .onChange((v: string) => {
                  const n = Number(v.trim());
                  this.counter = n >= 0 ? Math.floor(n) : 0;
                  this.dirty = true;
                })
            }

            if (this.selType === 'motp' || this.selType === 'yandex') {
              Text($r('app.string.pin_4'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .alignSelf(ItemAlign.Start)
              TextInput({ text: this.pin, placeholder: $r('app.string.eg_pin') })
                .type(InputType.Number)
                .maxLength(8)
                .onChange((v: string) => {
                  this.pin = v;
                })
            }
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          Column({ space: 12 }) {

            Column({ space: 8 }) {
              Text($r('app.string.issuer'))
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
                .alignSelf(ItemAlign.Start)
              TextInput({ text: this.issuer, placeholder: $r('app.string.issuer_ph') })
                .onChange((v: string) => {
                  this.issuer = v;
                })
              Text($r('app.string.name_account'))
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
                .alignSelf(ItemAlign.Start)
              TextInput({ text: this.name, placeholder: $r('app.string.name_ph') })
                .onChange((v: string) => {
                  this.name = v;
                })
              Text($r('app.string.note'))
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
                .alignSelf(ItemAlign.Start)
              TextInput({ text: this.note, placeholder: $r('app.string.note_ph') })
                .onChange((v: string) => {
                  this.note = v;
                })
              Row({ space: 8 }) {
                Text($r('app.string.favorite'))
                  .fontSize(13)
                  .fontColor($r('app.color.text_secondary'))
                Toggle({ type: ToggleType.Switch, isOn: this.favorite })
                  .onChange((on: boolean) => {
                    this.favorite = on;
                  })
              }
              .alignSelf(ItemAlign.Start)

              Text($r('app.string.group'))
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
                .alignSelf(ItemAlign.Start)
              if (this.allGroups.length === 0) {
                Text($r('app.string.no_groups_yet'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .alignSelf(ItemAlign.Start)
              } else {
                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(
                    this.allGroups,
                    (g: VaultGroupModel) => {
                      Button(g.name)
                        .fontSize(13)
                        .height(32)
                        .backgroundColor(this.inGroups.includes(g.uuid)
                          ? $r('app.color.accent') : $r('app.color.page_background'))
                        .fontColor(this.inGroups.includes(g.uuid)
                          ? Color.White : $r('app.color.text_secondary'))
                        .borderRadius(Rad.PILL)
                        .borderWidth(1)
                        .borderColor($r('app.color.divider'))
                        .margin({ right: 8, bottom: 8 })
                        .onClick(() => {
                          this.onToggleGroup(g.uuid);
                        })
                    },
                    (g: VaultGroupModel): string => g.uuid
                  )
                }
                .width('100%')
              }
            }
            .padding(Sp.LG)
            .width('100%')
            .backgroundColor($r('app.color.card_background'))
            .borderRadius(Rad.CARD)
            .borderWidth(1)
            .borderColor($r('app.color.divider'))

            Row({ space: 12 }) {
              Button(this.dirty ? $r('app.string.save_dirty') : $r('app.string.save'))
                .layoutWeight(1)
                .onClick(() => {
                  this.onSave();
                })
              Button($r('app.string.delete_entry'))
                .fontColor($r('app.color.danger'))
                .backgroundColor($r('app.color.card_background'))
                .borderRadius(Rad.INPUT)
                .borderWidth(1)
                .borderColor($r('app.color.danger'))
                .layoutWeight(1)
                .onClick(() => {
                  this.onDelete();
                })
            }
            .width('100%')
          }
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .padding(Sp.LG)
    .backgroundColor($r('app.color.page_background'))
  }
}
