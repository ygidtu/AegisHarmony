// 外观：浅色 / 深色 / 跟随系统。
//
// 实现方式是用 ApplicationContext.setColorMode() 强制应用级配色模式，
// 而不是自己维护一套运行时主题变量——这样 resources/dark/element/color.json
// 里的那套深色值会被系统在配置变更时自动换上来，页面里所有 $r('app.color.*')
// 立即生效，不需要重启，也不用给每个组件传主题参数。
//
// 注意：setColorMode 只能在主线程、且窗口已创建、页面已加载后调用
// （文档明确写了，否则报 16000011）。所以 EntryAbility 在 loadContent 回调里调一次，
// 设置页改完之后再调一次即时生效；启动早期的调用失败只记日志，不阻塞流程。

import { preferences } from '@kit.ArkData';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xA6E1;
const TAG = 'AegisTheme';
const PREF_NAME = 'aegis_settings';
const K_MODE = 'appearance';

export const THEME_FOLLOW = 'follow';
export const THEME_LIGHT = 'light';
export const THEME_DARK = 'dark';

export interface ThemeOption {
  value: string;
}

export class AppTheme {
  private static pref: preferences.Preferences | null = null;
  private static mode: string = THEME_FOLLOW;

  static async init(ctx: common.Context): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, PREF_NAME);
      AppTheme.pref = p;
      const v = await p.get(K_MODE, THEME_FOLLOW);
      AppTheme.mode = AppTheme.norm(typeof v === 'string' ? v as string : THEME_FOLLOW);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'pref load failed: %{public}s', (e as Error).message);
    }
  }

  static options(): string[] {
    return [THEME_FOLLOW, THEME_LIGHT, THEME_DARK];
  }

  static current(): string {
    return AppTheme.mode;
  }

  static label(v: string): ResourceStr {
    if (v === THEME_LIGHT) {
      return $r('app.string.appearance_light');
    }
    if (v === THEME_DARK) {
      return $r('app.string.appearance_dark');
    }
    return $r('app.string.appearance_follow');
  }

  private static norm(v: string): string {
    if (v === THEME_LIGHT || v === THEME_DARK) {
      return v;
    }
    return THEME_FOLLOW;
  }

  /** 存偏好并立刻生效 */
  static async set(ctx: common.Context, v: string): Promise<void> {
    AppTheme.mode = AppTheme.norm(v);
    try {
      if (AppTheme.pref !== null) {
        await AppTheme.pref.put(K_MODE, AppTheme.mode);
        await AppTheme.pref.flush();
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'pref save failed: %{public}s', (e as Error).message);
    }
    AppTheme.apply(ctx);
  }

  /**
   * 把当前模式应用到应用级配置。
   * 窗口未创建时系统会抛 16000011，这里吞掉——EntryAbility 会在 loadContent 之后再调一次。
   */
  static apply(ctx: common.Context): void {
    let cm: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    if (AppTheme.mode === THEME_LIGHT) {
      cm = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    } else if (AppTheme.mode === THEME_DARK) {
      cm = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    }
    try {
      ctx.getApplicationContext().setColorMode(cm);
      hilog.info(DOMAIN, TAG, 'color mode applied: %{public}s', AppTheme.mode);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'setColorMode failed: %{public}s', (e as Error).message);
    }
  }
}
