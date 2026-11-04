// 手动添加条目页：类型 / 发行方 / 名称 / 密钥 / 高级参数（算法、位数、周期、计数器、PIN）/ 分组。
// 保存时直接构造 VaultEntryModel，经 VaultStore.addEntry + save() 重加密落盘（对齐 Android EditEntryActivity）。

import { router, promptAction } from '@kit.ArkUI';
import { Sp, Rad, H } from '../core/ui/Tokens';
import { TopBar } from '../core/ui/TopBar';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { VaultStore } from '../vault/VaultStore';
import { frameworkPrimitives } from '../core/crypto/framework';
import {
  Algo, OtpInfoModel, OtpType, VaultEntryModel, VaultGroupModel,
  base32Decode, base32Encode, hexEncode, generateOtp,
} from '../core/index';

const store = VaultStore.instance();
const prims = frameworkPrimitives();

const TYPES: string[] = ['totp', 'hotp', 'steam', 'motp', 'yandex'];
const ALGOS: string[] = ['SHA1', 'SHA256', 'SHA512', 'MD5'];

function typeLabel(t: string): string {
  switch (t) {
    case 'totp':
      return 'TOTP';
    case 'hotp':
      return 'HOTP';
    case 'steam':
      return 'Steam';
    case 'motp':
      return 'MOTP';
    case 'yandex':
      return 'Yandex';
    default:
      return t;
  }
}

function toOtpType(s: string): OtpType {
  if (s === 'hotp' || s === 'steam' || s === 'motp' || s === 'yandex') {
    return s;
  }
  return 'totp';
}

function toAlgo(s: string): Algo {
  if (s === 'SHA256' || s === 'SHA512' || s === 'MD5') {
    return s;
  }
  return 'SHA1';
}

/** 随机 UUID v4（复用 cryptoFramework 随机源，与内核 uuid 语义一致） */
function newUuidV4(): string {
  const rand = cryptoFramework.createRandom();
  const blob = rand.generateRandomSync(16);
  const b: Uint8Array = blob.data;
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const hex = hexEncode(b);
  return `${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-` +
    `${hex.substring(16, 20)}-${hex.substring(20, 32)}`;
}

@Entry
@Component
struct AddEntry {
  @State selType: string = 'totp';
  @State issuer: string = '';
  @State name: string = '';
  @State secret: string = '';
  @State note: string = '';
  @State selAlgo: string = 'SHA1';
  @State digits: number = 6;
  @State period: number = 30;
  @State counterText: string = '0';
  @State pin: string = '';
  @State inGroups: string[] = [];
  @State allGroups: VaultGroupModel[] = [];
  @State preview: string = '';
  @State saving: boolean = false;

  aboutToAppear(): void {
    if (store.status !== 'unlocked') {
      promptAction.showToast({ message: $r('app.string.add_locked'), duration: 2000 });
      router.back();
      return;
    }
    this.allGroups = store.listGroups();
  }

  // ---------- 类型切换时的默认参数（对齐 Aegis 各类型默认值） ----------
  private onTypeChange(t: string): void {
    this.selType = t;
    this.preview = '';
    switch (t) {
      case 'steam':
        this.digits = 5;
        this.period = 30;
        this.selAlgo = 'SHA1';
        this.pin = '';
        break;
      case 'hotp':
        this.digits = 6;
        this.selAlgo = 'SHA1';
        this.pin = '';
        break;
      case 'motp':
        this.digits = 6;
        this.period = 10;
        this.selAlgo = 'MD5';
        break;
      case 'yandex':
        this.digits = 8;
        this.period = 30;
        this.selAlgo = 'SHA256';
        break;
      default:
        this.digits = 6;
        this.period = 30;
        this.selAlgo = 'SHA1';
        this.pin = '';
        break;
    }
  }

  private isTimed(): boolean {
    return this.selType === 'totp' || this.selType === 'steam';
  }

  private needsPin(): boolean {
    return this.selType === 'motp' || this.selType === 'yandex';
  }

  private digitsOptions(): number[] {
    if (this.selType === 'totp' || this.selType === 'hotp') {
      return [6, 8];
    }
    return [];
  }

  private periodOptions(): number[] {
    if (this.selType === 'totp') {
      return [30, 60];
    }
    return [];
  }

  private cleanSecret(): string {
    let s = this.secret.replace(/\s/g, '');
    s = s.split('=').join('');
    return s.toUpperCase();
  }

  private async onGenSecret(): Promise<void> {
    try {
      const rand = cryptoFramework.createRandom();
      const blob = rand.generateRandomSync(20);
      this.secret = base32Encode(blob.data);
      this.preview = '';
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.random_key_failed'), duration: 2000 });
    }
  }

  private toggleGroup(guuid: string): void {
    if (this.inGroups.includes(guuid)) {
      this.inGroups = this.inGroups.filter((u: string): boolean => u !== guuid);
    } else {
      this.inGroups.push(guuid);
    }
  }

  /** 校验并构造条目；不合法时返回 null（needToast=true 时弹提示） */
  private buildEntry(needToast: boolean): VaultEntryModel | null {
    const issuer = this.issuer.trim();
    const name = this.name.trim();
    if (issuer.length === 0 && name.length === 0) {
      if (needToast) {
        promptAction.showToast({ message: $r('app.string.need_issuer_or_name'), duration: 2200 });
      }
      return null;
    }
    const clean = this.cleanSecret();
    if (clean.length === 0) {
      if (needToast) {
        promptAction.showToast({ message: $r('app.string.need_secret'), duration: 2200 });
      }
      return null;
    }
    let secretBytes: Uint8Array;
    try {
      secretBytes = base32Decode(clean);
    } catch (e) {
      if (needToast) {
        promptAction.showToast({ message: $r('app.string.invalid_base32'), duration: 2500 });
      }
      return null;
    }
    if (secretBytes.length === 0) {
      if (needToast) {
        promptAction.showToast({ message: $r('app.string.secret_empty'), duration: 2200 });
      }
      return null;
    }
    let pin = '';
    if (this.needsPin()) {
      pin = this.pin.trim();
      if (pin.length === 0) {
        if (needToast) {
          promptAction.showToast({ message: $r('app.string.pin4_required', typeLabel(this.selType)), duration: 2400 });
        }
        return null;
      }
    }
    let counter = 0;
    if (this.selType === 'hotp') {
      const c = Number(this.counterText.trim());
      counter = c >= 0 ? Math.floor(c) : 0;
    }
    const info: OtpInfoModel = {
      secretB32: base32Encode(secretBytes),
      secret: secretBytes,
      algo: toAlgo(this.selAlgo),
      digits: this.digits,
      period: this.period,
      counter: counter,
      pin: pin,
    };
    const entry: VaultEntryModel = {
      type: toOtpType(this.selType),
      uuid: newUuidV4(),
      name: name,
      issuer: issuer,
      note: this.note,
      favorite: false,
      icon: null,
      iconMime: null,
      iconHash: null,
      info: info,
      groups: this.inGroups.filter((u: string): boolean => store.findGroup(u) !== null),
    };
    return entry;
  }

  private async onPreview(): Promise<void> {
    const e = this.buildEntry(true);
    if (e === null) {
      return;
    }
    try {
      const out = await generateOtp(prims, e);
      this.preview = out.code;
    } catch (err) {
      this.preview = '';
      promptAction.showToast({ message: $r('app.string.preview_failed', (err as Error).message), duration: 2500 });
    }
  }

  private async onSave(): Promise<void> {
    if (this.saving) {
      return;
    }
    const e = this.buildEntry(true);
    if (e === null) {
      return;
    }
    this.saving = true;
    try {
      if (!store.addEntry(e)) {
        promptAction.showToast({ message: $r('app.string.dup_entry'), duration: 2500 });
        return;
      }
      await store.save();
      const label = e.issuer.length > 0 ? `${e.issuer}: ${e.name}` : e.name;
      promptAction.showToast({ message: $r('app.string.added_typed', typeLabel(this.selType), label), duration: 1800 });
      router.back();
    } catch (err) {
      promptAction.showToast({ message: $r('app.string.save_failed', (err as Error).message), duration: 2600 });
    } finally {
      this.saving = false;
    }
  }

  @Builder
  FieldLabel(text: ResourceStr) {
    Text(text)
      .fontSize(13)
      .fontColor($r('app.color.text_secondary'))
      .alignSelf(ItemAlign.Start)
  }

  @Styles
  cardStyle() {
    .padding(Sp.LG)
    .width('100%')
    .backgroundColor($r('app.color.card_background'))
    .borderRadius(Rad.CARD)
    .borderWidth(1)
    .borderColor($r('app.color.divider'))
  }

  build() {
    Column({ space: 12 }) {
      TopBar({
        pageTitle: $r('app.string.add_entry'),
        onBack: (): void => {
          router.back();
        },
      })

      Scroll() {
        Column({ space: 12 }) {
          // 类型
          Column({ space: 8 }) {
            this.FieldLabel($r('app.string.type'))
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(TYPES, (t: string) => {
                Button(typeLabel(t))
                  .fontSize(13)
                  .height(32)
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
          }
          .cardStyle()

          // 基本信息
          Column({ space: 8 }) {
            this.FieldLabel($r('app.string.issuer_ph'))
            TextInput({ text: this.issuer, placeholder: $r('app.string.eg_issuer') })
              .onChange((v: string) => {
                this.issuer = v;
                this.preview = '';
              })
            this.FieldLabel($r('app.string.account_name'))
            TextInput({ text: this.name, placeholder: $r('app.string.eg_account') })
              .onChange((v: string) => {
                this.name = v;
                this.preview = '';
              })
            this.FieldLabel($r('app.string.secret_field'))
            TextInput({ text: this.secret, placeholder: $r('app.string.eg_secret') })
              .onChange((v: string) => {
                this.secret = v;
                this.preview = '';
              })
            Row({ space: 8 }) {
              Button($r('app.string.gen_random_key'))
                .fontSize(12)
                .height(30)
                .backgroundColor($r('app.color.page_background'))
                .fontColor($r('app.color.accent'))
                .borderRadius(Rad.PILL)
                .borderWidth(1)
                .borderColor($r('app.color.divider'))
                .onClick(() => {
                  this.onGenSecret();
                })
              if (this.preview.length > 0) {
                Text($r('app.string.preview_line', this.preview))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.accent'))
                  .letterSpacing(1)
              }
              Blank()
            }
            .width('100%')
            this.FieldLabel($r('app.string.note_ph'))
            TextInput({ text: this.note, placeholder: $r('app.string.note') })
              .onChange((v: string) => {
                this.note = v;
              })
          }
          .cardStyle()

          // 高级参数
          Column({ space: 8 }) {
            this.FieldLabel($r('app.string.advanced'))
            Row() {
              Text($r('app.string.algo_line', this.selAlgo, this.digits))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
              Text(this.selType === 'hotp'
                ? $r('app.string.meta_counter', this.counterText) : $r('app.string.meta_period', this.period))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            }
            .alignSelf(ItemAlign.Start)

            if (this.selType !== 'steam' && this.selType !== 'yandex') {
              this.FieldLabel($r('app.string.algo'))
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(ALGOS, (a: string) => {
                  Button(a)
                    .fontSize(12)
                    .height(28)
                    .backgroundColor(this.selAlgo === a
                      ? $r('app.color.accent') : $r('app.color.page_background'))
                    .fontColor(this.selAlgo === a ? Color.White : $r('app.color.text_secondary'))
                    .borderRadius(Rad.PILL)
                    .borderWidth(1)
                    .borderColor($r('app.color.divider'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.selAlgo = a;
                      this.preview = '';
                    })
                }, (a: string): string => a)
              }
              .width('100%')
            }

            if (this.digitsOptions().length > 0) {
              this.FieldLabel($r('app.string.digits'))
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.digitsOptions(), (d: number) => {
                  Button($r('app.string.digits_n', d))
                    .fontSize(12)
                    .height(28)
                    .backgroundColor(this.digits === d
                      ? $r('app.color.accent') : $r('app.color.page_background'))
                    .fontColor(this.digits === d ? Color.White : $r('app.color.text_secondary'))
                    .borderRadius(Rad.PILL)
                    .borderWidth(1)
                    .borderColor($r('app.color.divider'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.digits = d;
                      this.preview = '';
                    })
                }, (d: number): string => String(d))
              }
              .width('100%')
            }

            if (this.periodOptions().length > 0) {
              this.FieldLabel($r('app.string.period_sec'))
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.periodOptions(), (p: number) => {
                  Button(`${p}s`)
                    .fontSize(12)
                    .height(28)
                    .backgroundColor(this.period === p
                      ? $r('app.color.accent') : $r('app.color.page_background'))
                    .fontColor(this.period === p ? Color.White : $r('app.color.text_secondary'))
                    .borderRadius(Rad.PILL)
                    .borderWidth(1)
                    .borderColor($r('app.color.divider'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.period = p;
                      this.preview = '';
                    })
                }, (p: number): string => String(p))
              }
              .width('100%')
            }

            if (this.selType === 'hotp') {
              this.FieldLabel($r('app.string.start_counter'))
              TextInput({ text: this.counterText, placeholder: '0' })
                .type(InputType.Number)
                .onChange((v: string) => {
                  this.counterText = v;
                  this.preview = '';
                })
            }

            if (this.needsPin()) {
              this.FieldLabel($r('app.string.pin_4'))
              TextInput({ text: this.pin, placeholder: $r('app.string.eg_pin') })
                .type(InputType.Number)
                .maxLength(8)
                .onChange((v: string) => {
                  this.pin = v;
                  this.preview = '';
                })
            }
          }
          .cardStyle()

          // 分组
          Column({ space: 8 }) {
            this.FieldLabel($r('app.string.groups_multi'))
            if (this.allGroups.length === 0) {
              Text($r('app.string.no_groups_yet'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .alignSelf(ItemAlign.Start)
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.allGroups, (g: VaultGroupModel) => {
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
                      this.toggleGroup(g.uuid);
                    })
                }, (g: VaultGroupModel): string => g.uuid)
              }
              .width('100%')
            }
          }
          .cardStyle()

          Row({ space: 12 }) {
            Button($r('app.string.preview_code'))
              .layoutWeight(1)
              .height(42)
              .fontSize(15)
              .backgroundColor($r('app.color.card_background'))
              .fontColor($r('app.color.accent'))
              .borderRadius(Rad.INPUT)
              .borderWidth(1)
              .borderColor($r('app.color.divider'))
              .onClick(() => {
                this.onPreview();
              })
            Button(this.saving ? $r('app.string.saving') : $r('app.string.save'))
              .layoutWeight(1)
              .height(42)
              .fontSize(15)
              .enabled(!this.saving)
              .onClick(() => {
                this.onSave();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding(Sp.LG)
    .backgroundColor($r('app.color.page_background'))
  }
}
