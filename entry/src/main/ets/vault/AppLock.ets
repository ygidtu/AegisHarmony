// 应用级安全策略：后台自动锁定 + 隐私窗口（防截屏/任务卡打码）。
// 自动锁定时长持久化在 preferences（'aegis_settings'），由 EntryAbility 在前后台切换时判定。

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

const PREF_NAME = 'aegis_settings';
const KEY_AUTOLOCK = 'autoLockSeconds';
const DEFAULT_SECONDS = 60;

/** 可选自动锁定阈值（秒）：0=立即，-1=不自动锁定 */
export const AUTOLOCK_OPTIONS: number[] = [0, 30, 60, 300, -1];

export class AppLock {
  private static timeout: number = DEFAULT_SECONDS;
  private static bgAt: number = 0;
  private static pref: preferences.Preferences | null = null;

  /** 读取/初始化设置（EntryAbility.onCreate 调用） */
  static async init(ctx: common.Context): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, PREF_NAME);
      AppLock.pref = p;
      const v = await p.get(KEY_AUTOLOCK, DEFAULT_SECONDS);
      AppLock.timeout = AppLock.normalize(typeof v === 'number' ? v as number : DEFAULT_SECONDS);
    } catch (e) {
      AppLock.timeout = DEFAULT_SECONDS;
    }
  }

  private static normalize(v: number): number {
    for (const o of AUTOLOCK_OPTIONS) {
      if (o === v) {
        return v;
      }
    }
    return DEFAULT_SECONDS;
  }

  static current(): number {
    return AppLock.timeout;
  }

  static async set(v: number): Promise<void> {
    AppLock.timeout = AppLock.normalize(v);
    if (AppLock.pref !== null) {
      await AppLock.pref.put(KEY_AUTOLOCK, AppLock.timeout);
      await AppLock.pref.flush();
    }
  }

  /** 选项文案走资源，返回 Resource 让 Text 直接渲染（切换语言后立即跟着变） */
  static label(v: number): ResourceStr {
    switch (v) {
      case 0:
        return $r('app.string.autolock_now_desc');
      case 30:
        return $r('app.string.autolock_30s');
      case 60:
        return $r('app.string.autolock_1m');
      case 300:
        return $r('app.string.autolock_5m');
      case -1:
        return $r('app.string.autolock_never');
      default:
        return $r('app.string.autolock_seconds', v);
    }
  }

  /** 退到后台时记录时间戳 */
  static markBackground(): void {
    AppLock.bgAt = Date.now();
  }

  /** 回到前台时判定：后台停留是否已超过阈值 */
  static shouldLock(): boolean {
    if (AppLock.bgAt === 0) {
      return false;
    }
    if (AppLock.timeout < 0) {
      return false;
    }
    const elapsed = Date.now() - AppLock.bgAt;
    return elapsed >= AppLock.timeout * 1000;
  }

  static clearMark(): void {
    AppLock.bgAt = 0;
  }

  /** 隐私窗口：开启后截屏为空白、多任务卡片打码 */
  static async applyPrivacy(win: window.Window, on: boolean): Promise<void> {
    try {
      await win.setWindowPrivacyMode(on);
    } catch (e) {
      // 权限缺失或平台不支持时静默降级（module.json5 已声明 PRIVACY_WINDOW）
    }
  }
}
