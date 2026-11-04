import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { AppLock } from '../vault/AppLock';
import { AppTheme } from '../vault/AppTheme';
import { AppLocale } from '../vault/AppLocale';
import { AutoBackup } from '../vault/AutoBackup';
import { VaultStore } from '../vault/VaultStore';
import { L10n } from '../core/util/L10n';

const DOMAIN = 0x0000;
const TAG = 'AegisHarmony';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'Ability onCreate');
    // 自动锁定阈值（偏好存储），失败时回落默认 60s
    AppLock.init(this.context).catch((e: Error) => {
      hilog.warn(DOMAIN, TAG, 'AppLock.init failed: %{public}s', e.message);
    });
    // 语言（跟随系统 / 中文 / English）：同样槽位先读偏好，窗口就绪后应用
    AppLocale.init(this.context).catch((e: Error) => {
      hilog.warn(DOMAIN, TAG, 'AppLocale.init failed: %{public}s', e.message);
    });
    // 外观（浅色/深色/跟随系统）：先读偏好，窗口就绪后再真正应用
    AppTheme.init(this.context).catch((e: Error) => {
      hilog.warn(DOMAIN, TAG, 'AppTheme.init failed: %{public}s', e.message);
    });
    // 自动备份配置 + 快照目录
    AutoBackup.init(this.context).catch((e: Error) => {
      hilog.warn(DOMAIN, TAG, 'AutoBackup.init failed: %{public}s', e.message);
    });
    // Resource -> string 的取值入口（分组名等需要参与拼接的文案）
    L10n.init(this.context);

    // otpauth:// and otpauth-migration:// links arrive here.
    // The parser and vault import flow will be wired up in the compatibility phase.
    if (want.uri) {
      hilog.info(DOMAIN, TAG, 'Received URI: %{public}s', want.uri);
      AppStorage.setOrCreate<string>('pendingUri', want.uri);
    }
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (want.uri) {
      hilog.info(DOMAIN, TAG, 'Received URI in onNewWant: %{public}s', want.uri);
      AppStorage.setOrCreate<string>('pendingUri', want.uri);
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content: %{public}s', JSON.stringify(err) ?? '');
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
      // 外观模式必须在窗口创建 + 页面加载后才生效（否则系统报 16000011）
      AppTheme.apply(this.context);
      AppLocale.apply(this.context);
      // 隐私窗口：验证码列表不允许截屏/录屏，多任务卡片自动打码
      windowStage.getMainWindow().then((win: window.Window) => {
        AppLock.applyPrivacy(win, true);
      }).catch((e: Error) => {
        hilog.warn(DOMAIN, TAG, 'privacy mode failed: %{public}s', e.message);
      });
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'Ability onForeground');
    const store = VaultStore.instance();
    if (store.status === 'unlocked' && AppLock.shouldLock()) {
      store.lock();
      hilog.info(DOMAIN, TAG, 'auto-lock triggered (background timeout)');
    }
    AppLock.clearMark();
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'Ability onBackground');
    AppLock.markBackground();
    // 退到后台时补一次到期备份（此刻库仍处于解锁态）
    VaultStore.instance().autoBackupNow(false).catch((e: Error) => {
      hilog.warn(DOMAIN, TAG, 'auto backup on background failed: %{public}s', e.message);
    });
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'Ability onDestroy');
  }
}
