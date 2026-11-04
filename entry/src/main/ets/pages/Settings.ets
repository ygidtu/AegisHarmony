// 设置页（D 阶段）：导出加密/明文备份、修改主密码、立即锁定、关于。
// 仅 unlocked 状态提供导出/改密；locked 状态只显示关于。

import { VaultStore } from '../vault/VaultStore';
import { BioAuth } from '../vault/BioAuth';
import { AutoBackup } from '../vault/AutoBackup';
import { AppLock, AUTOLOCK_OPTIONS } from '../vault/AppLock';
import { AppTheme } from '../vault/AppTheme';
import { AppLocale, LANG_FOLLOW } from '../vault/AppLocale';
import { frameworkPrimitives } from '../core/crypto/framework';
import { saveVaultFile } from '../vault/FileIO';
import {
  RandomSource, encryptVault, contentToJson, vaultFileToJsonText,
} from '../core/index';
import { router, promptAction } from '@kit.ArkUI';
import { Sp, Rad, H } from '../core/ui/Tokens';
import { L10n } from '../core/util/L10n';
import { TopBar } from '../core/ui/TopBar';
import { common } from '@kit.AbilityKit';

const store = VaultStore.instance();
const prims = frameworkPrimitives();
const randBytes: RandomSource = (len: number): Uint8Array => prims.generateRandomBytes(len);

@CustomDialog
struct NewPasswordDialog {
  controller: CustomDialogController;
  @State pw: string = '';
  @State pw2: string = '';
  @State err: ResourceStr = '';
  @State errOn: boolean = false;
  title: ResourceStr = $r('app.string.change_master_pw');
  hint: ResourceStr = $r('app.string.new_pw_hint');
  /** 允许两个框都留空：此时以空串回调，调用方按「用主密码」处理（导出加密备份用） */
  allowEmpty: boolean = false;
  onConfirm: (pw: string) => void = () => {};

  build() {
    Column({ space: 10 }) {
      Text(this.title)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text(this.hint)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
      TextInput({ placeholder: this.allowEmpty ? $r('app.string.backup_pw_ph') : $r('app.string.new_pw'), text: this.pw })
        .type(InputType.Password)
        .width('85%')
        .onChange((v: string) => {
          this.pw = v;
        })
      TextInput({ placeholder: this.allowEmpty ? $r('app.string.new_pw_again_empty') : $r('app.string.new_pw_confirm'), text: this.pw2 })
        .type(InputType.Password)
        .width('85%')
        .onChange((v: string) => {
          this.pw2 = v;
        })
      if (this.errOn) {
        Text(this.err)
          .fontSize(12)
          .fontColor($r('app.color.danger'))
      }
      Row({ space: 16 }) {
        Button($r('app.string.cancel'))
          .onClick(() => {
            this.controller.close();
          })
        Button(this.allowEmpty && this.pw.length === 0 && this.pw2.length === 0 ? $r('app.string.use_master_pw') : $r('app.string.ok'))
          .onClick(() => {
            if (this.pw.length === 0) {
              if (this.allowEmpty && this.pw2.length === 0) {
                this.err = '';
                this.errOn = false;
                this.controller.close();
                this.onConfirm('');
                return;
              }
              this.err = this.allowEmpty ? $r('app.string.empty_rules') : $r('app.string.pw_empty');
              this.errOn = true;
              return;
            }
            if (this.pw !== this.pw2) {
              this.err = $r('app.string.pw_mismatch');
              this.errOn = true;
              return;
            }
            const p = this.pw;
            this.pw = '';
            this.pw2 = '';
            this.err = '';
            this.errOn = false;
            this.controller.close();
            this.onConfirm(p);
          })
      }
    }
    .padding(Sp.XL)
    .backgroundColor($r('app.color.page_background'))
  }
}

// 自动锁定阈值选择对话框（选项来自 AppLock.AUTOLOCK_OPTIONS）
@CustomDialog
struct AutoLockDialog {
  controller: CustomDialogController;
  onPick: (v: number) => void = (v: number): void => {};
  @State cur: number = 60;

  aboutToAppear(): void {
    this.cur = AppLock.current();
  }

  build() {
    Column({ space: 8 }) {
      Text($r('app.string.autolock'))
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .alignSelf(ItemAlign.Start)
      Text($r('app.string.autolock_hint'))
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .alignSelf(ItemAlign.Start)
      Column({ space: 0 }) {
        ForEach(AUTOLOCK_OPTIONS, (v: number) => {
          Row({ space: 8 }) {
            Text(AppLock.label(v))
              .fontSize(15)
              .fontColor(this.cur === v ? $r('app.color.accent') : $r('app.color.text_primary'))
              .layoutWeight(1)
              .textAlign(TextAlign.Start)
            if (this.cur === v) {
              Text('\u2713')
                .fontSize(16)
                .fontColor($r('app.color.accent'))
            }
          }
          .width('100%')
          .padding({ top: 12, bottom: 12 })
          .onClick(() => {
            this.onPick(v);
            this.controller.close();
          })
        }, (v: number): string => String(v))
      }
      .width('100%')
      .margin({ top: 4 })

      Button($r('app.string.cancel'))
        .fontSize(14)
        .height(36)
        .width('100%')
        .backgroundColor($r('app.color.page_background'))
        .fontColor($r('app.color.text_secondary'))
        .borderRadius(Rad.INPUT)
        .borderWidth(1)
        .borderColor($r('app.color.divider'))
        .onClick(() => {
          this.controller.close();
        })
    }
    .padding(Sp.XL)
    .backgroundColor($r('app.color.page_background'))
  }
}

@Component
struct SettingsRow {
  @Prop label: ResourceStr = '';
  @Prop usable: boolean = true;
  @Prop hint: ResourceStr = '';
  /** 右侧显示的当前值（自动锁定这类"标签+取值"的行用） */
  @Prop value: ResourceStr = '';
  action: () => void = () => {};

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(15)
          .fontColor(this.usable ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
        if (!this.usable && this.hint !== '') {
          Text(this.hint)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.value !== '') {
        Text(this.value)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
      }
      Text('\u203a')
        .fontSize(18)
        .fontColor(this.usable ? $r('app.color.text_secondary') : $r('app.color.divider'))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 13, bottom: 13 })
    .opacity(this.usable ? 1 : 0.55)
    .onClick(() => {
      if (this.usable) {
        this.action();
      } else {
        promptAction.showToast({
          message: this.hint !== '' ? this.hint : $r('app.string.unavailable'),
          duration: 1500,
        });
      }
    })
  }
}

@Entry
@Component
struct Settings {
  @State status: string = '';
  @State entryTotal: number = 0;
  @State groupTotal: number = 0;
  @State busy: boolean = false;
  @State msg: ResourceStr = '';
  @State msgOn: boolean = false;
  @State bioOn: boolean = false;
  @State groupTotal2: number = 0;
  @State autoLock: number = 60;
  @State theme: string = 'follow';
  @State lang: string = LANG_FOLLOW;
  private autoLockDialog: CustomDialogController = new CustomDialogController({
    builder: AutoLockDialog({
      onPick: (v: number): void => {
        this.onPickAutoLock(v);
      },
    }),
    autoCancel: true,
  });
  private pwDialog: CustomDialogController = new CustomDialogController({
    builder: NewPasswordDialog({
      onConfirm: (pw: string): void => {
        this.doChangePassword(pw);
      },
    }),
    autoCancel: true,
  });

  aboutToAppear(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    BioAuth.init(ctx.filesDir);
    this.refresh();
  }

  onPageShow(): void {
    // 从分组管理/锁定等返回时同步状态，避免文案陈旧
    this.refresh();
  }

  /** 语言选项文案：中文/English 用各自语言书写，跟随系统走资源 */
  private langLabel(v: string): ResourceStr {
    if (v === 'zh-Hans') {
      return '简体中文';
    }
    if (v === 'en-US') {
      return 'English';
    }
    return $r('app.string.follow_system');
  }

  private statusWord(): string {
    if (this.status === 'unlocked') {
      return L10n.of($r('app.string.status_unlocked'));
    }
    return this.status === 'locked' ? L10n.of($r('app.string.status_locked')) : L10n.of($r('app.string.status_empty'));
  }

  private setMsg(v: ResourceStr): void {
    this.msg = v;
    this.msgOn = true;
  }


  private refresh(): void {
    this.status = store.status;
    this.entryTotal = store.entryCount();
    this.groupTotal = store.groupCount();
    this.bioOn = BioAuth.hasSlot();
    this.autoLock = AppLock.current();
    this.theme = AppTheme.current();
    this.lang = AppLocale.current();
  }

  private async onPickAutoLock(v: number): Promise<void> {
    try {
      await AppLock.set(v);
    } catch (e) {
      // 持久化失败不影响内存生效
    }
    this.autoLock = AppLock.current();
    this.setMsg($r('app.string.autolock_set', AppLock.label(this.autoLock)));
  }

  private async onToggleBio(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      if (!this.bioOn) {
        if (store.masterKey === null) {
          this.setMsg($r('app.string.unlock_to_enable_bio'));
        } else {
          await BioAuth.enroll(store.masterKey);
          this.setMsg($r('app.string.bio_enabled'));
        }
      } else {
        await BioAuth.remove();
        this.bioOn = false;
        this.setMsg($r('app.string.bio_disabled'));
      }
    } catch (e) {
      this.setMsg($r('app.string.bio_op_failed', (e as Error).message));
    } finally {
      this.refresh();
      this.busy = false;
    }
  }

  private async doExportEncrypted(): Promise<void> {
    if (store.content === null || this.busy) {
      return;
    }
    this.busy = true;
    try {
      const pw = this.backupPw;
      let text = '';
      let note: ResourceStr = '';
      if (pw.length === 0) {
        // 留空 → 用主密码：直接把当前库的密文原样导出。
        // vault.json 本身就是「主密码派生的 masterKey + 密码槽」包裹的产物，
        // 复制字节出去即可用同一个主密码打开（本应用或 Android Aegis 都能导入），
        // 不用重新派生密钥，也不必把主密码再要一遍。
        const raw = store.vaultFileText();
        if (raw === null || raw.length === 0) {
          throw new Error(L10n.of($r('app.string.vault_unreadable')));
        }
        text = raw;
        note = $r('app.string.enc_with_master');
      } else {
        // 单独设了备份密码：新槽重新包裹 masterKey，相当于换一把钥匙开同一把锁
        const cobj = contentToJson(store.content);
        text = await encryptVault(prims, cobj, pw, randBytes);
        note = $r('app.string.enc_with_backup_pw');
      }
      await saveVaultFile(text, 'aegis-harmony-encrypted.json');
      this.setMsg($r('app.string.encrypted_exported'));
    } catch (e) {
      this.setMsg($r('app.string.export_failed', (e as Error).message));
    } finally {
      this.backupPw = '';
      this.busy = false;
    }
  }

  // 导出加密备份使用的密码：留空表示沿用主密码
  private backupPw: string = '';

  private askBackupPassword(): void {
    // 用系统输入对话框不可行（无文本输入），复用自定义对话框
    this.pwDialog2.open();
  }

  private pwDialog2: CustomDialogController = new CustomDialogController({
    builder: NewPasswordDialog({
      title: $r('app.string.export_encrypted'),
      hint: $r('app.string.export_enc_hint'),
      allowEmpty: true,
      onConfirm: (pw: string): void => {
        this.backupPw = pw;
        this.doExportEncrypted();
      },
    }),
    autoCancel: true,
  });

  private async doExportPlain(): Promise<void> {
    if (store.content === null || this.busy) {
      return;
    }
    this.busy = true;
    try {
      const c = store.content;
      const json = vaultFileToJsonText({ content: c, headerSlots: null, headerParams: null, db: null });
      await saveVaultFile(json, 'aegis-harmony-plain.json');
      this.setMsg($r('app.string.plain_exported'));
    } catch (e) {
      this.setMsg($r('app.string.export_failed', (e as Error).message));
    } finally {
      this.busy = false;
    }
  }

  private async doChangePassword(pw: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await store.changePassword(pw);
      this.setMsg($r('app.string.master_pw_changed'));
      promptAction.showToast({ message: $r('app.string.master_pw_changed'), duration: 1500 });
    } catch (e) {
      this.setMsg($r('app.string.change_failed', (e as Error).message));
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column({ space: 14 }) {
      TopBar({
        pageTitle: $r('app.string.settings'),
        onBack: (): void => {
          router.back();
        },
      })

      Text($r('app.string.vault_status', this.statusWord(), this.entryTotal, this.groupTotal))
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .alignSelf(ItemAlign.Start)
      if (this.status !== 'unlocked' && this.status !== 'empty') {
        Row({ space: 6 }) {
          Text('⚠')
            .fontSize(13)
            .fontColor($r('app.color.warn_icon'))
          Text($r('app.string.locked_warn'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
        }
        .padding(Sp.MD)
        .width('100%')
        .backgroundColor($r('app.color.card_background'))
        .borderRadius(Rad.ROW)
        .borderWidth(1)
        .borderColor($r('app.color.warn_icon'))
      }

      // 外观：浅色 / 深色 / 跟随系统（应用级配色模式，切换即时生效）
      Column({ space: 10 }) {
        Text($r('app.string.appearance'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .alignSelf(ItemAlign.Start)
        Row({ space: 8 }) {
          ForEach(AppTheme.options(), (v: string) => {
            Text(AppTheme.label(v))
              .fontSize(13)
              .fontColor(this.theme === v ? Color.White : $r('app.color.text_primary'))
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .backgroundColor(this.theme === v ? $r('app.color.accent') : $r('app.color.page_background'))
              .borderRadius(Rad.CARD)
              .borderWidth(1)
              .borderColor($r('app.color.divider'))
              .onClick((): void => {
                AppTheme.set(getContext(this) as common.UIAbilityContext, v).then((): void => {
                  this.theme = AppTheme.current();
    this.lang = AppLocale.current();
                });
              })
          }, (v: string): string => v)
        }
        .width('100%')
        Text($r('app.string.appearance_hint'))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .alignSelf(ItemAlign.Start)
        Text($r('app.string.language'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .alignSelf(ItemAlign.Start)
          .margin({ top: 4 })
        Row({ space: 8 }) {
          ForEach(AppLocale.options(), (v: string) => {
            Text(this.langLabel(v))
              .fontSize(13)
              .fontColor(this.lang === v ? Color.White : $r('app.color.text_primary'))
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .backgroundColor(this.lang === v ? $r('app.color.accent') : $r('app.color.page_background'))
              .borderRadius(Rad.CARD)
              .borderWidth(1)
              .borderColor($r('app.color.divider'))
              .onClick((): void => {
                AppLocale.set(getContext(this) as common.UIAbilityContext, v).then((): void => {
                  this.lang = AppLocale.current();
                });
              })
          }, (v: string): string => `lang-${v}`)
        }
        .width('100%')
      }
      .padding(Sp.LG)
      .width('100%')
      .backgroundColor($r('app.color.card_background'))
      .borderRadius(Rad.CARD)
      .borderWidth(1)
      .borderColor($r('app.color.divider'))

      Column({ space: 0 }) {
        Text($r('app.string.backup_section'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .padding({ left: 16, top: 10, bottom: 4 })
          .alignSelf(ItemAlign.Start)
        SettingsRow({
          label: $r('app.string.auto_backup'),
          usable: true,
          hint: AutoBackup.statusText(),
          action: (): void => {
            router.pushUrl({ url: 'pages/BackupSettings' });
          },
        })
        Divider().color($r('app.color.divider')).margin({ left: 16 })
        SettingsRow({
          label: $r('app.string.export_encrypted'),
          usable: this.status === 'unlocked',
          hint: $r('app.string.export_enc_hint_short'),
          action: (): void => {
            this.askBackupPassword();
          },
        })
        Divider().color($r('app.color.divider')).margin({ left: 16 })
        SettingsRow({
          label: $r('app.string.export_plain'),
          usable: this.status === 'unlocked',
          hint: $r('app.string.export_plain_hint'),
          action: (): void => {
            this.doExportPlain();
          },
        })

        Text($r('app.string.security_section'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .padding({ left: 16, top: 14, bottom: 4 })
          .alignSelf(ItemAlign.Start)
        SettingsRow({
          label: $r('app.string.change_master_pw'),
          usable: this.status === 'unlocked',
          hint: $r('app.string.unlock_required'),
          action: (): void => {
            this.pwDialog.open();
          },
        })
        Divider().color($r('app.color.divider')).margin({ left: 16 })
        SettingsRow({
          label: this.bioOn ? $r('app.string.bio_off_label') : $r('app.string.bio_on_label'),
          usable: this.status === 'unlocked',
          hint: $r('app.string.unlock_required'),
          action: (): void => {
            this.onToggleBio();
          },
        })
        Divider().color($r('app.color.divider')).margin({ left: 16 })
        SettingsRow({
          label: $r('app.string.autolock'),
          value: AppLock.label(this.autoLock),
          usable: true,
          hint: '',
          action: (): void => {
            this.autoLockDialog.open();
          },
        })
        Divider().color($r('app.color.divider')).margin({ left: 16 })
        SettingsRow({
          label: $r('app.string.group_manage'),
          usable: this.status === 'unlocked',
          hint: $r('app.string.unlock_required'),
          action: (): void => {
            router.pushUrl({ url: 'pages/GroupManager' });
          },
        })
        Divider().color($r('app.color.divider')).margin({ left: 16 })
        SettingsRow({
          label: $r('app.string.lock_now'),
          usable: this.status === 'unlocked',
          hint: '',
          action: (): void => {
            store.lock();
            this.refresh();
          },
        })
      }
      .width('100%')
      .backgroundColor($r('app.color.card_background'))
      .borderRadius(Rad.CARD)
      .borderWidth(1)
      .borderColor($r('app.color.divider'))

      if (this.msgOn) {
        Text(this.msg)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .alignSelf(ItemAlign.Start)
      }

      Blank()
      Text($r('app.string.about_line1'))
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
      Text($r('app.string.about_line2'))
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
    .height('100%')
    .padding(Sp.LG)
    .backgroundColor($r('app.color.page_background'))
  }
}
