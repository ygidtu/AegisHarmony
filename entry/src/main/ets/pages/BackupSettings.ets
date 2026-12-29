// 自动备份设置页：开关、存放位置（私有目录 / 自选文件夹）、保留份数、备份密码、
// 立即备份、快照列表与另存。
//
// 触发方式：不再按小时轮询，改为「保管库内容一变更」就写一份快照（2 秒防抖合并密集操作）。
// 存放位置由用户自己选，两种选择的代价都当面写清楚：
//   - 应用私有目录：无需授权、最稳，但卸载应用会连备份一起删；
//   - 自选文件夹：卸载不丢，但目录对其他应用/文件管理器可见，有泄露风险。

import { router, promptAction } from '@kit.ArkUI';
import { Sp, Rad, H } from '../core/ui/Tokens';
import { TopBar } from '../core/ui/TopBar';
import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { VaultStore } from '../vault/VaultStore';
import { AutoBackup, KEEP_OPTIONS, NAMING_SINGLE, NAMING_TIMESTAMP, SnapshotInfo } from '../vault/AutoBackup';

const store = VaultStore.instance();

@Entry
@Component
struct BackupSettings {
  @State on: boolean = false;
  @State keep: number = 5;
  @State naming: string = NAMING_TIMESTAMP;
  @State hasPw: boolean = false;
  @State pwDraft: string = '';
  @State lastAt: number = 0;
  @State snapshots: SnapshotInfo[] = [];
  @State busy: boolean = false;
  @State msg: ResourceStr = '';
  @State msgOn: boolean = false;
  @State unlocked: boolean = false;
  @State isExternal: boolean = false;
  @State hasFolder: boolean = false;
  /** 自选文件夹的名字（未选时为字符串，显示处用资源兜底） */
  @State folderName: string = '';
  @State folderErr: string = '';

  aboutToAppear(): void {
    this.refresh();
  }

  onPageShow(): void {
    this.refresh();
  }

  private refresh(): void {
    this.on = AutoBackup.isOn();
    this.keep = AutoBackup.keepCount();
    this.naming = AutoBackup.namingMode();
    this.hasPw = AutoBackup.password().length > 0;
    this.lastAt = AutoBackup.lastAt();
    this.snapshots = AutoBackup.listSnapshots();
    this.unlocked = store.status === 'unlocked';
    this.isExternal = AutoBackup.isExternal();
    this.hasFolder = AutoBackup.externalUri().length > 0;
    this.folderName = this.hasFolder ? AutoBackup.dirLabel() : '';
  }

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  private async backupNow(): Promise<void> {
    if (!this.unlocked) {
      promptAction.showToast({ message: $r('app.string.backup_locked'), duration: 2000 });
      return;
    }
    this.busy = true;
    try {
      const name = await store.autoBackupNow(true);
      this.msg = name.length > 0 ? $r('app.string.backup_done', name) : $r('app.string.backup_skipped');
      this.msgOn = true;
      promptAction.showToast({ message: this.msg, duration: 2000 });
      this.refresh();
    } catch (e) {
      this.msg = $r('app.string.backup_failed', (e as Error).message);
      this.msgOn = true;
      promptAction.showToast({ message: this.msg, duration: 3000 });
    } finally {
      this.busy = false;
    }
  }

  private async saveOut(name: string): Promise<void> {
    try {
      const text = AutoBackup.readSnapshot(name);
      const opt = new picker.DocumentSaveOptions();
      opt.newFileNames = [name];
      const p = new picker.DocumentViewPicker(this.ctx());
      const uris = await p.save(opt);
      if (uris.length === 0) {
        return;
      }
      const f = await fileIo.open(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.write(f.fd, text);
      } finally {
        await fileIo.close(f);
      }
      promptAction.showToast({ message: $r('app.string.saved_out'), duration: 2000 });
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.save_out_failed', (e as Error).message), duration: 3000 });
    }
  }

  /** 选一个公共目录做备份目的地：picker 选目录 → 持久化授权 → 探针写入验证 */
  private async chooseFolder(): Promise<void> {
    this.busy = true;
    try {
      const uri = await AutoBackup.chooseFolder(this.ctx());
      if (uri.length === 0) {
        return;
      }
      this.folderErr = '';
      this.refresh();
      promptAction.showToast({ message: $r('app.string.folder_chosen', this.folderName), duration: 2500 });
    } catch (e) {
      // 原因（含 errno）留在页面上，toast 放不下这么长的技术信息
      this.folderErr = (e as Error).message;
      promptAction.showToast({ message: $r('app.string.folder_failed_toast'), duration: 2500 });
    } finally {
      this.busy = false;
    }
  }

  /** 重新检测已选目录是否可写：不换目录、不重新授权，只做一次真实写入验证 */
  private async retestFolder(): Promise<void> {
    this.busy = true;
    try {
      const err = await AutoBackup.retest();
      this.folderErr = err;
      this.refresh();
      promptAction.showToast({
        message: err.length === 0 ? $r('app.string.folder_writable') : $r('app.string.folder_still_unwritable'),
        duration: 2500,
      });
    } finally {
      this.busy = false;
    }
  }

  private async useSandbox(): Promise<void> {
    await AutoBackup.useSandbox();
    this.refresh();
  }

  private async useFolder(): Promise<void> {
    if (!this.hasFolder) {
      await this.chooseFolder();
      return;
    }
    const ok = await AutoBackup.useExternal();
    if (!ok) {
      await this.chooseFolder();
      return;
    }
    this.refresh();
  }

  private async forgetFolder(): Promise<void> {
    await AutoBackup.forgetFolder();
    this.refresh();
    promptAction.showToast({ message: $r('app.string.folder_revoked'), duration: 2000 });
  }

  @Builder
  SectionTitle(t: ResourceStr) {
    Text(t)
      .fontSize(12)
      .fontColor($r('app.color.text_secondary'))
      .padding({ left: 16, top: 14, bottom: 4 })
      .alignSelf(ItemAlign.Start)
  }

  @Builder
  Chip(label: ResourceStr, active: boolean, onTap: () => void) {
    Text(label)
      .fontSize(13)
      .fontColor(active ? Color.White : $r('app.color.text_primary'))
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .backgroundColor(active ? $r('app.color.accent') : $r('app.color.page_background'))
      .borderRadius(Rad.CARD)
      .onClick(onTap)
  }

  build() {
    Column() {
      // 顶栏（与其他二级页面共用 TopBar，不再单独用 Text('‹') 的形态）
      // 本页根容器没有内边距（旧顶栏自带），这里补上与页内 Scroll 一致的 12
      TopBar({
        pageTitle: $r('app.string.auto_backup'),
        onBack: (): void => {
          router.back();
        },
      })
        .padding({ left: Sp.MD, right: Sp.MD })

      Scroll() {
        Column({ space: 12 }) {
          // 总开关
          Column({ space: 6 }) {
            Row() {
              Column({ space: 2 }) {
                Text($r('app.string.auto_backup'))
                  .fontSize(15)
                  .fontColor($r('app.color.text_primary'))
                Text($r('app.string.auto_off_hint'))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.on })
                .selectedColor($r('app.color.accent'))
                .onChange((v: boolean): void => {
                  AutoBackup.setOn(v).then((): void => {
                    this.refresh();
                  });
                })
            }
            .width('100%')
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          // 存放位置：两种选择各有代价，由用户自己定
          Column({ space: 10 }) {
            Text($r('app.string.backup_location'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .alignSelf(ItemAlign.Start)

            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text($r('app.string.private_dir'))
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                Text($r('app.string.private_dir_hint'))
                  .fontSize(11)
                  .fontColor($r('app.color.warn'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text(this.isExternal ? '○' : '●')
                .fontSize(15)
                .fontColor(this.isExternal ? $r('app.color.text_secondary') : $r('app.color.accent'))
            }
            .width('100%')
            .padding(Sp.MD)
            .borderRadius(Rad.ROW)
            .borderWidth(1)
            .borderColor(this.isExternal ? $r('app.color.divider') : $r('app.color.accent'))
            .onClick((): void => {
              this.useSandbox();
            })

            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text($r('app.string.public_folder'))
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                Text(this.hasFolder ? this.folderName : $r('app.string.folder_not_chosen_hint'))
                  .fontSize(11)
                  .fontColor(this.hasFolder ? $r('app.color.text_secondary') : $r('app.color.warn'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text(this.isExternal ? '●' : '○')
                .fontSize(15)
                .fontColor(this.isExternal ? $r('app.color.accent') : $r('app.color.text_secondary'))
            }
            .width('100%')
            .padding(Sp.MD)
            .borderRadius(Rad.ROW)
            .borderWidth(1)
            .borderColor(this.isExternal ? $r('app.color.accent') : $r('app.color.divider'))
            .onClick((): void => {
              this.useFolder();
            })

            Row({ space: 8 }) {
              Button(this.hasFolder ? $r('app.string.change_folder') : $r('app.string.choose_folder'))
                .height(34)
                .fontSize(13)
                .enabled(!this.busy)
                .onClick((): void => {
                  this.chooseFolder();
                })
              if (this.hasFolder) {
                Button($r('app.string.test_writable'))
                  .height(34)
                  .fontSize(13)
                  .backgroundColor($r('app.color.page_background'))
                  .fontColor($r('app.color.text_primary'))
                  .borderWidth(1)
                  .borderColor($r('app.color.divider'))
                  .enabled(!this.busy)
                  .onClick((): void => {
                    this.retestFolder();
                  })
                Button($r('app.string.clear_permission'))
                  .height(34)
                  .fontSize(13)
                  .backgroundColor($r('app.color.page_background'))
                  .fontColor($r('app.color.text_primary'))
                  .borderWidth(1)
                  .borderColor($r('app.color.divider'))
                  .onClick((): void => {
                    this.forgetFolder();
                  })
              }
            }
            .width('100%')

            if (this.folderErr.length > 0) {
              Text(this.folderErr)
                .fontSize(11)
                .fontColor($r('app.color.danger'))
                .alignSelf(ItemAlign.Start)
            }

            Text(this.isExternal
              ? $r('app.string.folder_risk_external')
              : $r('app.string.folder_risk_private'))
              .fontSize(11)
              .fontColor($r('app.color.warn'))
              .alignSelf(ItemAlign.Start)
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          // 触发方式说明（替代原来的「备份间隔」）
          Column({ space: 4 }) {
            Text($r('app.string.trigger_title'))
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .alignSelf(ItemAlign.Start)
            Text($r('app.string.trigger_hint'))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          // 版本策略：时间戳多份 / 固定名覆盖
          Column({ space: 10 }) {
            Text($r('app.string.naming_title'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .alignSelf(ItemAlign.Start)

            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text($r('app.string.naming_ts'))
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                Text($r('app.string.naming_ts_hint'))
                  .fontSize(11)
                  .fontColor($r('app.color.text_secondary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text(this.naming === NAMING_TIMESTAMP ? '●' : '○')
                .fontSize(15)
                .fontColor(this.naming === NAMING_TIMESTAMP ? $r('app.color.accent') : $r('app.color.text_secondary'))
            }
            .width('100%')
            .padding(Sp.MD)
            .borderRadius(Rad.ROW)
            .borderWidth(1)
            .borderColor(this.naming === NAMING_TIMESTAMP ? $r('app.color.accent') : $r('app.color.divider'))
            .onClick((): void => {
              AutoBackup.setNaming(NAMING_TIMESTAMP).then((): void => {
                this.refresh();
              });
            })

            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text($r('app.string.naming_single'))
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                Text($r('app.string.naming_single_hint'))
                  .fontSize(11)
                  .fontColor($r('app.color.text_secondary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text(this.naming === NAMING_SINGLE ? '●' : '○')
                .fontSize(15)
                .fontColor(this.naming === NAMING_SINGLE ? $r('app.color.accent') : $r('app.color.text_secondary'))
            }
            .width('100%')
            .padding(Sp.MD)
            .borderRadius(Rad.ROW)
            .borderWidth(1)
            .borderColor(this.naming === NAMING_SINGLE ? $r('app.color.accent') : $r('app.color.divider'))
            .onClick((): void => {
              AutoBackup.setNaming(NAMING_SINGLE).then((): void => {
                this.refresh();
              });
            })

            Text(this.naming === NAMING_SINGLE
              ? $r('app.string.naming_note_single')
              : $r('app.string.naming_note_ts'))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
              .alignSelf(ItemAlign.Start)
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          // 保留份数（仅时间戳策略有意义）
          if (this.naming !== NAMING_SINGLE) {
          Column({ space: 10 }) {
            Text($r('app.string.keep_title'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .alignSelf(ItemAlign.Start)
            Row({ space: 8 }) {
              ForEach(KEEP_OPTIONS, (k: number) => {
                this.Chip($r('app.string.keep_recent_n', k), this.keep === k, (): void => {
                  AutoBackup.setKeep(k).then((): void => {
                    this.refresh();
                  });
                });
              }, (k: number): string => `k${k}`)
            }
            .width('100%')
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))
          }

          // 备份密码
          Column({ space: 10 }) {
            Text(this.hasPw ? $r('app.string.bk_pw_set') : $r('app.string.bk_pw_unset'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .alignSelf(ItemAlign.Start)
            Row({ space: 8 }) {
              TextInput({ text: this.pwDraft, placeholder: this.hasPw ? $r('app.string.bk_pw_replace_ph') : $r('app.string.bk_pw_reuse_ph') })
                .type(InputType.Password)
                .height(40)
                .layoutWeight(1)
                .backgroundColor($r('app.color.page_background'))
                .borderRadius(Rad.INPUT)
                .onChange((v: string): void => {
                  this.pwDraft = v;
                })
              Button($r('app.string.save'))
                .height(40)
                .fontSize(14)
                .enabled(this.pwDraft.length > 0)
                .onClick((): void => {
                  AutoBackup.setPassword(this.pwDraft).then((): void => {
                    this.pwDraft = '';
                    this.refresh();
                    promptAction.showToast({ message: $r('app.string.bk_pw_saved'), duration: 1500 });
                  });
                })
              if (this.hasPw) {
                Button($r('app.string.clear'))
                  .height(40)
                  .fontSize(14)
                  .backgroundColor($r('app.color.page_background'))
                  .fontColor($r('app.color.text_primary'))
                  .onClick((): void => {
                    AutoBackup.setPassword('').then((): void => {
                      this.refresh();
                      promptAction.showToast({ message: $r('app.string.bk_pw_cleared'), duration: 2000 });
                    });
                  })
              }
            }
            .width('100%')
            Text($r('app.string.bk_pw_hint'))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          // 立即备份
          Column({ space: 8 }) {
            Row() {
              Column({ space: 2 }) {
                Text($r('app.string.last_backup'))
                  .fontSize(13)
                  .fontColor($r('app.color.text_secondary'))
                Text(AutoBackup.formatTime(this.lastAt))
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Button(this.busy ? $r('app.string.backing_up') : $r('app.string.backup_now'))
                .height(38)
                .fontSize(14)
                .enabled(!this.busy && this.unlocked)
                .onClick((): void => {
                  this.backupNow();
                })
            }
            .width('100%')
            if (this.msgOn) {
              Text(this.msg)
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            }
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          // 快照列表
          Column({ space: 0 }) {
            Row() {
              Text($r('app.string.snapshots_count', this.snapshots.length))
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
                .layoutWeight(1)
              if (this.snapshots.length > 0) {
                Text($r('app.string.clear_all'))
                  .fontSize(13)
                  .fontColor($r('app.color.danger'))
                  .onClick((): void => {
                    const n = AutoBackup.clearAll();
                    this.refresh();
                    promptAction.showToast({ message: $r('app.string.snapshots_cleared_n', n), duration: 1500 });
                  })
              }
            }
            .width('100%')
            .padding({ bottom: 6 })
            if (this.snapshots.length === 0) {
              Text($r('app.string.no_snapshots_yet'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .padding({ top: 6, bottom: 4 })
            }
            ForEach(this.snapshots, (s: SnapshotInfo) => {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(s.name)
                    .fontSize(12)
                    .fontColor($r('app.color.text_primary'))
                  Text(`${AutoBackup.sizeText(s.size)} · ${AutoBackup.formatTime(s.ts)}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_secondary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Text($r('app.string.save_as'))
                  .fontSize(13)
                  .fontColor($r('app.color.accent'))
                  .onClick((): void => {
                    this.saveOut(s.name);
                  })
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              Divider().color($r('app.color.divider'))
            }, (s: SnapshotInfo): string => s.name)
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          // 风险说明（随存放位置变化）
          Column({ space: 6 }) {
            Text(this.isExternal
              ? $r('app.string.snap_external_note')
              : $r('app.string.snap_private_note'))
              .fontSize(12)
              .fontColor(this.isExternal ? $r('app.color.text_secondary') : $r('app.color.warn'))
              .alignSelf(ItemAlign.Start)
            Text($r('app.string.snap_tip'))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .alignSelf(ItemAlign.Start)
          }
          .padding(Sp.LG)
          .width('100%')
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))

          Row()
            .height(20)
        }
        .padding({ left: 12, right: 12, top: 12 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_background'))
  }
}
