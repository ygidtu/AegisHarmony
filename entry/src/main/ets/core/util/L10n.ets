/**
 * 字符串资源取值：把 Resource 转成可参与拼接的 string。
 *
 * 为什么需要：`$r()` 返回 Resource，不能 `+` 拼接、没有 `.length`。凡是「全部」
 * 「未分组」这类要参与模板串、或要判空的分组名，都必须先取到 string。
 *
 * 为什么不做成 `getContext(this)`：那个调用需要组件实例，无法在工具函数里用。
 * 这里沿用 AutoBackup 的做法，在 Ability 启动时注入 resourceManager；取不到时
 * 返回空串并保持静默——宁可少一段分组名，也不让列表渲染抛异常。
 */
import { resourceManager } from '@kit.LocalizationKit';

export class L10n {
  private static rm: resourceManager.ResourceManager | null = null;

  static init(ctx: Context): void {
    L10n.rm = ctx.resourceManager;
  }

  static of(key: Resource): string {
    const rm = L10n.rm;
    if (rm === null) {
      return '';
    }
    try {
      return rm.getStringSync(key.id);
    } catch (e) {
      return '';
    }
  }
}
