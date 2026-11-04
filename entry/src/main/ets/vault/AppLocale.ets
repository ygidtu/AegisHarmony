// 语言：跟随系统 / 简体中文 / English。
//
// 资源本身放在 resources/base（中文，缺省兜底）与 resources/en_US（英文），
// 系统语言是 en* 时自动走英文——大多数用户不需要动这里。
// 应用内切换用 ApplicationContext.setLanguage()，和 setColorMode 一样必须在
// 窗口创建 + 页面加载后调用（否则报 16000011），所以 EntryAbility 在 loadContent
// 回调里应用一次，设置页改完再应用一次（配置变更后页面会自动按新资源重建）。

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xA6E1;
const TAG = 'AegisLocale';
const PREF_NAME = 'aegis_settings';
const K_LANG = 'appLang';
const K_FORCED = 'appLangForced';

/** '' = 跟随系统 */
export const LANG_FOLLOW = '';
export const LANG_ZH = 'zh-Hans';
export const LANG_EN = 'en-US';

export class AppLocale {
  private static pref: preferences.Preferences | null = null;
  /** 默认中文：本应用原本就是中文界面，升级后不应突然变成英文 */
  private static mode: string = LANG_ZH;
  /** 之前是否用 setLanguage 强设过语言：强设过就必须显式复位，否则会一直沿用 */
  private static forced: boolean = false;

  static async init(ctx: common.Context): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, PREF_NAME);
      AppLocale.pref = p;
      const v = await p.get(K_LANG, LANG_ZH);
      const f = await p.get(K_FORCED, false);
      AppLocale.mode = typeof v === 'string' ? v as string : LANG_ZH;
      AppLocale.forced = f === true;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'pref load failed: %{public}s', (e as Error).message);
    }
  }

  static options(): string[] {
    return [LANG_FOLLOW, LANG_ZH, LANG_EN];
  }

  static current(): string {
    return AppLocale.mode;
  }

  static async set(ctx: common.Context, v: string): Promise<void> {
    AppLocale.mode = v === LANG_ZH || v === LANG_EN ? v : LANG_FOLLOW;
    try {
      if (AppLocale.pref !== null) {
        await AppLocale.pref.put(K_LANG, AppLocale.mode);
        await AppLocale.pref.put(K_FORCED, AppLocale.mode !== LANG_FOLLOW);
        await AppLocale.pref.flush();
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'pref save failed: %{public}s', (e as Error).message);
    }
    AppLocale.apply(ctx);
  }

  /** 系统语言归一成资源目录认识的形式 */
  private static systemLang(): string {
    try {
      const s = i18n.System.getSystemLanguage();
      return s.toLowerCase().startsWith('zh') ? LANG_ZH : LANG_EN;
    } catch (e) {
      return LANG_EN;
    }
  }

  static apply(ctx: common.Context): void {
    try {
      if (AppLocale.mode !== LANG_FOLLOW) {
        ctx.getApplicationContext().setLanguage(AppLocale.mode);
        AppLocale.forced = true;
        hilog.info(DOMAIN, TAG, 'language applied: %{public}s', AppLocale.mode);
        return;
      }
      if (AppLocale.forced) {
        // 从"强设"切回"跟随系统"：显式设成当前系统语言，把之前的强设覆盖掉
        ctx.getApplicationContext().setLanguage(AppLocale.systemLang());
        AppLocale.forced = false;
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'setLanguage failed: %{public}s', (e as Error).message);
    }
  }
}
