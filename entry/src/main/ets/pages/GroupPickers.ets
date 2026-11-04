// 分组选择对话框（批量入口共用）：
//  - BatchGroupDialog：主页长按批量模式——对已勾选条目批量 加入/移出 分组（多选分组）
//  - GroupMembersDialog：分组管理页——给一个分组勾选成员条目
// 控制器必须字段级构造（方法内 new 的控制器不会被框架注入 -> this.controller undefined 崩溃）；
// 每次打开的动态入参经模块级单例 ctx 传递（builder 参数在建控制器时已固化，不能按次动态改）。
// 勾选即时写入内存（store.toggleEntryGroup），「完成」由调用方 save() 重加密落盘。

import { VaultStore } from '../vault/VaultStore';
import { VaultEntryModel, VaultGroupModel } from '../core/index';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { promptAction } from '@kit.ArkUI';
import { Sp, Rad, H } from '../core/ui/Tokens';

const store = VaultStore.instance();

export interface MemberRow {
  uuid: string;
  label: string;
  sub: string;
  inGroup: boolean;
}

/** 批量弹窗动态入参：Index 打开前写入 */
export class BatchGroupCtx {
  sel: string[] = [];
  addMode: boolean = true;
}
export const batchGroupCtx = new BatchGroupCtx();

/** 成员弹窗动态入参：GroupManager 打开前写入 */
export class MembersCtx {
  guuid: string = '';
  name: string = '';
}
export const membersCtx = new MembersCtx();

function entryLabel(e: VaultEntryModel): string {
  return e.issuer.length > 0 ? `${e.issuer} \u00b7 ${e.name}` : (e.name.length > 0 ? e.name : '(\u672a\u547d\u540d)');
}

@CustomDialog
export struct GroupMembersDialog {
  controller: CustomDialogController;
  @State titleName: string = '';
  @State rows: MemberRow[] = [];
  @State total: number = 0;
  onCommit: () => void = () => {};

  aboutToAppear(): void {
    this.titleName = membersCtx.name;
    this.reload();
  }

  private reload(): void {
    const c = store.content;
    const rs: MemberRow[] = [];
    let n = 0;
    if (c !== null) {
      for (const e of c.entries) {
        const isIn = e.groups.includes(membersCtx.guuid);
        if (isIn) {
          n++;
        }
        const row: MemberRow = { uuid: e.uuid, label: entryLabel(e), sub: e.type.toUpperCase(), inGroup: isIn };
        rs.push(row);
      }
    }
    this.total = n;
    this.rows = rs;
  }

  build() {
    Column({ space: 10 }) {
      Text(`\u300c${this.titleName}\u300d\u7684\u6210\u5458`)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text(this.total > 0 ? `\u5df2\u5305\u542b ${this.total} \u4e2a\u6761\u76ee\uff08\u52fe\u9009\u52a0\u5165 / \u53d6\u6d88\u79fb\u51fa\uff09` : '\u5c1a\u672a\u5305\u542b\u6761\u76ee\uff0c\u52fe\u9009\u5373\u53ef\u52a0\u5165')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
      Scroll() {
        Column({ space: 0 }) {
          ForEach(
            this.rows,
            (r: MemberRow) => {
              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text(r.label)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(r.sub)
                    .fontSize(10)
                    .fontColor($r('app.color.text_secondary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Checkbox()
                  .select(r.inGroup)
                  .selectedColor($r('app.color.accent'))
                  .onChange((v: boolean) => {
                    if (v !== r.inGroup) {
                      store.toggleEntryGroup(r.uuid, membersCtx.guuid);
                      this.reload();
                    }
                  })
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              Divider().color($r('app.color.divider'))
            },
            (r: MemberRow): string => r.uuid
          )
        }
        .width('100%')
      }
      .height(320)
      .width('100%')
      .scrollBar(BarState.Auto)

      Button('\u5b8c\u6210')
        .width('60%')
        .backgroundColor($r('app.color.accent'))
        .onClick(() => {
          this.controller.close();
          this.onCommit();
        })
    }
    .padding(Sp.XL)
    .width('92%')
    .backgroundColor($r('app.color.page_background'))
    .borderRadius(Rad.DIALOG)
  }
}

@CustomDialog
export struct BatchGroupDialog {
  controller: CustomDialogController;
  @State addMode: boolean = true;
  @State count: number = 0;
  @State groups: VaultGroupModel[] = [];
  @State picked: string[] = [];
  @State newName: string = '';
  onConfirmPick: (uuids: string[]) => void = () => {};

  aboutToAppear(): void {
    this.addMode = batchGroupCtx.addMode;
    this.count = batchGroupCtx.sel.length;
    this.groups = store.listGroups();
    this.picked = [];
    hilog.info(0x0000, 'AegisGroup', 'batch dialog opened addMode=%{public}d count=%{public}d groups=%{public}d',
      this.addMode ? 1 : 0, this.count, this.groups.length);
  }

  private isPicked(uuid: string): boolean {
    return this.picked.includes(uuid);
  }

  /** 就地新建分组：立即落盘；加入模式下自动勾选新分组 */
  private async createAndPick(): Promise<void> {
    const name = this.newName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '\u8bf7\u8f93\u5165\u5206\u7ec4\u540d\u79f0', duration: 1500 });
      return;
    }
    const gid = store.createGroup(name);
    if (gid === null) {
      promptAction.showToast({ message: `\u300c${name}\u300d\u5df2\u5b58\u5728`, duration: 1800 });
      return;
    }
    try {
      await store.save();
    } catch (e) {
      promptAction.showToast({ message: '\u65b0\u5efa\u5931\u8d25\uff1a' + (e as Error).message, duration: 2500 });
      return;
    }
    this.groups = store.listGroups();
    this.newName = '';
    if (this.addMode) {
      const next = this.picked.slice();
      next.push(gid);
      this.picked = next;
    }
    promptAction.showToast({ message: `\u5df2\u65b0\u5efa\u300c${name}\u300d`, duration: 1500 });
  }

  build() {
    Column({ space: 12 }) {
      Text(this.addMode ? '\u6279\u91cf\u52a0\u5165\u5206\u7ec4' : '\u6279\u91cf\u79fb\u51fa\u5206\u7ec4')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text(`\u5c06\u5bf9\u5df2\u52fe\u9009\u7684 ${this.count} \u4e2a\u6761\u76ee${this.addMode ? '\u6dfb\u52a0' : '\u79fb\u9664'}\u4ee5\u4e0b\u5206\u7ec4\uff08\u53ef\u591a\u9009\uff09`)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
      if (this.groups.length === 0) {
        Text('\u5c1a\u65e0\u5206\u7ec4\uff0c\u5728\u4e0b\u65b9\u8f93\u5165\u540d\u79f0\u5373\u53ef\u65b0\u5efa')
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      } else {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(
            this.groups,
            (g: VaultGroupModel) => {
              Button(g.name)
                .fontSize(13)
                .height(32)
                .backgroundColor(this.isPicked(g.uuid) ? $r('app.color.accent') : $r('app.color.page_background'))
                .fontColor(this.isPicked(g.uuid) ? Color.White : $r('app.color.text_secondary'))
                .borderRadius(Rad.PILL)
                .borderWidth(1)
                .borderColor($r('app.color.divider'))
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  if (this.isPicked(g.uuid)) {
                    this.picked = this.picked.filter((u: string): boolean => u !== g.uuid);
                  } else {
                    const next = this.picked.slice();
                    next.push(g.uuid);
                    this.picked = next;
                  }
                })
            },
            (g: VaultGroupModel): string => g.uuid
          )
        }
        .width('100%')
      }
      Row({ space: 8 }) {
        TextInput({ text: this.newName, placeholder: '\u65b0\u5efa\u5206\u7ec4\u540d\u79f0' })
          .height(38)
          .layoutWeight(1)
          .backgroundColor($r('app.color.card_background'))
          .borderRadius(Rad.INPUT)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))
          .onChange((v: string) => {
            this.newName = v;
          })
          .onSubmit(() => {
            this.createAndPick();
          })
        Button('\u65b0\u5efa')
          .height(38)
          .fontSize(13)
          .backgroundColor(this.newName.trim().length === 0 ? $r('app.color.divider') : $r('app.color.accent'))
          .fontColor(this.newName.trim().length === 0 ? $r('app.color.text_secondary') : Color.White)
          .enabled(this.newName.trim().length > 0)
          .onClick(() => {
            this.createAndPick();
          })
      }
      .width('100%')

      Row({ space: 16 }) {
        Button('\u53d6\u6d88')
          .backgroundColor($r('app.color.page_background'))
          .fontColor($r('app.color.text_secondary'))
          .borderRadius(Rad.CARD)
          .borderWidth(1)
          .borderColor($r('app.color.divider'))
          .onClick(() => {
            this.controller.close();
          })
        Button('\u786e\u5b9a')
          .backgroundColor(this.picked.length === 0 ? $r('app.color.divider') : $r('app.color.accent'))
          .fontColor(this.picked.length === 0 ? $r('app.color.text_secondary') : Color.White)
          .borderRadius(Rad.CARD)
          .onClick(() => {
            if (this.picked.length === 0) {
              return;
            }
            const ids = this.picked.slice();
            this.controller.close();
            this.onConfirmPick(ids);
          })
      }
    }
    .padding(Sp.XL)
    .width('92%')
    .backgroundColor($r('app.color.page_background'))
    .borderRadius(Rad.DIALOG)
  }
}
