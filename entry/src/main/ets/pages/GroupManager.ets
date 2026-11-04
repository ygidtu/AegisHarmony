// 分组管理页：新建 / 重命名 / 删除分组（对齐 Android Aegis GroupsActivity）。
// 仅 unlocked 可进入（Settings 已拦截）；任何改动立即重加密落盘。

import { VaultStore, VaultGroupRow } from '../vault/VaultStore';
import { GroupMembersDialog, membersCtx } from './GroupPickers';
import { frameworkPrimitives } from '../core/crypto/framework';
import { RandomSource } from '../core/index';
import { tapHaptic } from '../core/util/Haptic';
import { router, promptAction } from '@kit.ArkUI';
import { TopBar } from '../core/ui/TopBar';
import { Sp, Rad, H } from '../core/ui/Tokens';
import { common } from '@kit.AbilityKit';

const store = VaultStore.instance();
const prims = frameworkPrimitives();
const randBytes: RandomSource = (len: number): Uint8Array => prims.generateRandomBytes(len);
void randBytes;

@CustomDialog
struct GroupNameDialog {
  controller: CustomDialogController;
  @State value: string = '';
  title: ResourceStr = $r('app.string.new_group');
  @State err: ResourceStr = '';
  @State errOn: boolean = false;
  onConfirm: (name: string) => void = () => {};

  build() {
    Column({ space: 10 }) {
      Text(this.title)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      TextInput({ placeholder: $r('app.string.group_name_ph'), text: this.value })
        .width('85%')
        .onChange((v: string) => {
          this.value = v;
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
        Button($r('app.string.ok'))
          .onClick(() => {
            const n = this.value.trim();
            if (n.length === 0) {
              this.err = $r('app.string.name_required');
              this.errOn = true;
              return;
            }
            this.value = '';
            this.err = '';
            this.errOn = false;
            this.controller.close();
            this.onConfirm(n);
          })
      }
    }
    .padding(Sp.XL)
    .backgroundColor($r('app.color.page_background'))
  }
}

@Component
struct GroupRow {
  @Prop g: VaultGroupRow = { uuid: '', name: '', usage: 0 };
  @Prop pos: number = 0;
  @Prop total: number = 0;
  onRename: (uuid: string, name: string) => void = () => {};
  onMembers: (uuid: string, name: string) => void = () => {};
  onDelete: (uuid: string, name: string, usage: number) => void = () => {};
  onMove: (uuid: string, delta: number) => void = () => {};

  // 长按起拖的触感反馈。系统长按阈值约 500ms，这里 460ms 略早一点，体感更"跟手"
  private holdTimer: number = -1;
  private holdX: number = 0;
  private holdY: number = 0;

  aboutToDisappear(): void {
    this.clearHold();
  }

  private clearHold(): void {
    if (this.holdTimer >= 0) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
    }
  }

  /**
   * 仅在左侧把手/名称区观察长按：
   * 按住 460ms 震一次（此时系统即将判定为拖拽）；抬手、或移动超过 12vp 立即取消，
   * 避免"想滚列表"却被误震。不消费事件、不注册手势，因此不会与 List 的拖拽排序抢手势。
   */
  private watchHold(event: TouchEvent): void {
    const points: TouchObject[] = event.touches;
    if (points.length === 0) {
      this.clearHold();
      return;
    }
    const p: TouchObject = points[0];
    if (event.type === TouchType.Down) {
      this.holdX = p.x;
      this.holdY = p.y;
      this.clearHold();
      this.holdTimer = setTimeout((): void => {
        this.holdTimer = -1;
        tapHaptic();
      }, 460);
    } else if (event.type === TouchType.Move) {
      if (Math.abs(p.x - this.holdX) > 12 || Math.abs(p.y - this.holdY) > 12) {
        this.clearHold();
      }
    } else {
      this.clearHold();
    }
  }

  build() {
    Row({ space: 8 }) {
      // 左侧「拖拽把手 + 名称」区：既是拖拽暗示，也是长按震动/起拖的落手区域（避开右侧按钮）
      Row({ space: 8 }) {
        Text('⠿')
          .fontSize(15)
          .fontColor($r('app.color.text_secondary'))
          .width(14)
          .textAlign(TextAlign.Center)

        Column({ space: 2 }) {
          Text(this.g.name)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.g.usage > 0 ? $r('app.string.usage_entries', this.g.usage) : $r('app.string.no_entries'))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .layoutWeight(1)
      .onTouch((event: TouchEvent): void => {
        this.watchHold(event);
      })

      Column() {
        Text('▲')
          .fontSize(9)
          .fontColor(this.pos > 0 ? $r('app.color.accent') : $r('app.color.divider'))
          .padding({ top: 3, bottom: 3, left: 4, right: 4 })
          .onClick(() => {
            if (this.pos > 0) {
              this.onMove(this.g.uuid, -1);
            }
          })
        Text('▼')
          .fontSize(9)
          .fontColor(this.pos < this.total - 1 ? $r('app.color.accent') : $r('app.color.divider'))
          .padding({ top: 3, bottom: 3, left: 4, right: 4 })
          .onClick(() => {
            if (this.pos < this.total - 1) {
              this.onMove(this.g.uuid, 1);
            }
          })
      }
      .width(22)
      .justifyContent(FlexAlign.Center)

      Button($r('app.string.members'))
        .fontSize(11)
        .height(26)
        .backgroundColor($r('app.color.accent'))
        .fontColor(Color.White)
        .borderRadius(Rad.CARD)
        .onClick(() => {
          this.onMembers(this.g.uuid, this.g.name);
        })
      Button($r('app.string.rename'))
        .fontSize(11)
        .height(26)
        .backgroundColor($r('app.color.page_background'))
        .fontColor($r('app.color.accent'))
        .borderRadius(Rad.CARD)
        .borderWidth(1)
        .borderColor($r('app.color.divider'))
        .onClick(() => {
          this.onRename(this.g.uuid, this.g.name);
        })
      Button($r('app.string.delete'))
        .fontSize(11)
        .height(26)
        .fontColor($r('app.color.danger'))
        .backgroundColor($r('app.color.page_background'))
        .borderRadius(Rad.CARD)
        .borderWidth(1)
        .borderColor($r('app.color.danger'))
        .onClick(() => {
          this.onDelete(this.g.uuid, this.g.name, this.g.usage);
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
  }
}

@Entry
@Component
struct GroupManager {
  @State rows: VaultGroupRow[] = [];
  @State locked: boolean = false;
  @State busy: boolean = false;
  private dialogTitle: ResourceStr = $r('app.string.new_group');
  private editingUuid: string = '';
  private nameDialog: CustomDialogController = new CustomDialogController({
    builder: GroupNameDialog({
      title: this.dialogTitle,
      onConfirm: (name: string): void => {
        this.applyName(name);
      },
    }),
    autoCancel: true,
  });

  aboutToAppear(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    void ctx;
    this.refresh();
  }

  onPageShow(): void {
    this.refresh();
  }

  private refresh(): void {
    this.locked = store.status !== 'unlocked';
    this.rows = store.listGroupRows();
  }

  private openCreate(): void {
    if (this.busy || this.locked) {
      return;
    }
    this.editingUuid = '';
    this.dialogTitle = $r('app.string.new_group');
    this.nameDialog = new CustomDialogController({
      builder: GroupNameDialog({
        title: $r('app.string.new_group'),
        onConfirm: (name: string): void => {
          this.applyName(name);
        },
      }),
      autoCancel: true,
    });
    this.nameDialog.open();
  }

  private openRename(uuid: string, current: string): void {
    if (this.busy || this.locked) {
      return;
    }
    this.editingUuid = uuid;
    this.nameDialog = new CustomDialogController({
      builder: GroupNameDialog({
        title: $r('app.string.rename'),
        value: current,
        onConfirm: (name: string): void => {
          this.applyName(name);
        },
      }),
      autoCancel: true,
    });
    this.nameDialog.open();
  }

  private applyName(name: string): void {
    if (this.editingUuid.length === 0) {
      const gid = store.createGroup(name);
      if (gid === null) {
        promptAction.showToast({ message: $r('app.string.create_failed'), duration: 2000 });
        return;
      }
    } else {
      if (!store.renameGroup(this.editingUuid, name)) {
        promptAction.showToast({ message: $r('app.string.rename_failed'), duration: 2000 });
        return;
      }
    }
    this.persist($r('app.string.saved'));
  }

  // 成员弹窗控制器字段级构造一次，动态入参经 membersCtx 传
  private membersCtrl: CustomDialogController = new CustomDialogController({
    builder: GroupMembersDialog({
      onCommit: (): void => {
        this.persist($r('app.string.group_updated'));
      },
    }),
    autoCancel: true,
  });

  private openMembers(uuid: string, name: string): void {
    if (this.busy || this.locked) {
      return;
    }
    membersCtx.guuid = uuid;
    membersCtx.name = name;
    this.membersCtrl.open();
  }

  private askDelete(uuid: string, name: string, usage: number): void {
    if (this.busy || this.locked) {
      return;
    }
    const b0: promptAction.Button = { text: $r('app.string.cancel'), color: '#888888' };
    const b1: promptAction.Button = { text: $r('app.string.delete_group'), color: '#D32F2F' };
    const btns: promptAction.Button[] = [b0, b1];
    const opts: promptAction.ShowDialogOptions = {
      title: $r('app.string.delete_group'),
      message: usage > 0
        ? $r('app.string.delete_group_q', name, usage)
        : $r('app.string.delete_empty_group_q', name),
      buttons: btns,
    };
    promptAction.showDialog(opts).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 1) {
        store.deleteGroup(uuid);
        this.persist($r('app.string.group_deleted'));
      }
    }).catch((): void => {
      // 用户关闭
    });
  }

  /** 上移 / 下移一个分组（顺序即筛选标签与列表内的显示顺序），立即落盘 */
  private moveGroup(uuid: string, delta: number): void {
    if (!store.moveGroup(uuid, delta)) {
      return;
    }
    this.refresh();
    this.persist($r('app.string.order_updated'));
  }

  /** 拖拽排序：ForEach.onMove 拖动过程中会连续回调，先改内存并刷新，停顿后再落盘一次 */
  private dragSaveTimer: number = -1;

  private onDragSort(from: number, to: number): void {
    if (this.locked || this.busy) {
      return;
    }
    if (!store.moveGroupTo(from, to)) {
      return;
    }
    this.refresh();
    if (this.dragSaveTimer >= 0) {
      clearTimeout(this.dragSaveTimer);
    }
    this.dragSaveTimer = setTimeout((): void => {
      this.dragSaveTimer = -1;
      this.persist($r('app.string.order_updated'));
    }, 600);
  }

  private async persist(toast: ResourceStr): Promise<void> {
    this.busy = true;
    try {
      await store.save();
      promptAction.showToast({ message: toast, duration: 1500 });
      this.refresh();
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.write_failed_short', (e as Error).message), duration: 2500 });
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column({ space: 12 }) {
      TopBar({
        pageTitle: $r('app.string.group_manage'),
        onBack: (): void => {
          router.back();
        },
      }) {
        Button($r('app.string.new_group_plus'))
          .fontSize(13)
          .height(H.CHIP_LG)
          .backgroundColor(this.locked ? $r('app.color.card_background') : $r('app.color.accent'))
          .fontColor(this.locked ? $r('app.color.text_secondary') : Color.White)
          .borderRadius(Rad.PILL)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))
          .enabled(!this.locked)
          .onClick(() => {
            this.openCreate();
          })
      }

      if (this.locked) {
        Row({ space: 6 }) {
          Text('⚠')
            .fontSize(13)
            .fontColor($r('app.color.warn_icon'))
          Text($r('app.string.groups_locked'))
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

      if (this.rows.length > 0 && !this.locked) {
        Text($r('app.string.drag_hint'))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ left: 4 })
      }

      if (this.rows.length === 0 && !this.locked) {
        Column({ space: 8 }) {
          Text($r('app.string.no_groups_empty'))
            .fontSize(15)
            .fontColor($r('app.color.text_secondary'))
          Text($r('app.string.groups_hint'))
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .textAlign(TextAlign.Center)
        }
        .padding(Sp.XL)
        .width('100%')
        .backgroundColor($r('app.color.card_background'))
        .borderRadius(Rad.CARD)
        .borderWidth(1)
        .borderColor($r('app.color.divider'))
      } else {
        List({ space: 0 }) {
          ForEach(
            this.rows,
            (g: VaultGroupRow, idx: number) => {
              ListItem() {
                GroupRow({
                  g,
                  pos: idx,
                  total: this.rows.length,
                  onMembers: (uuid: string, name: string): void => {
                    this.openMembers(uuid, name);
                  },
                  onRename: (uuid: string, name: string): void => {
                    this.openRename(uuid, name);
                  },
                  onDelete: (uuid: string, name: string, usage: number): void => {
                    this.askDelete(uuid, name, usage);
                  },
                  onMove: (uuid: string, delta: number): void => {
                    this.moveGroup(uuid, delta);
                  },
                })
              }
            },
            (g: VaultGroupRow): string => g.uuid
          )
          .onMove((from: number, to: number): void => {
            this.onDragSort(from, to);
          })
        }
        .divider({ strokeWidth: 1, color: $r('app.color.divider'), startMargin: 16, endMargin: 0 })
        .layoutWeight(1)
        .width('100%')
        .backgroundColor($r('app.color.card_background'))
        .borderRadius(Rad.CARD)
        .borderWidth(1)
        .borderColor($r('app.color.divider'))
      }

      Blank()
    }
    .width('100%')
    .height('100%')
    .padding(Sp.LG)
    .backgroundColor($r('app.color.page_background'))
  }
}
