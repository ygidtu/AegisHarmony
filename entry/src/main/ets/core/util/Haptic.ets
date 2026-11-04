import { vibrator } from '@kit.SensorServiceKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0A61;
const TAG: string = 'AegisHaptic';

/**
 * 轻触反馈：15ms 极短震动，用于「长按已激活、操作已被接管」这类瞬时确认。
 *
 * 三条硬性约束：
 * 1. 必须声明 ohos.permission.VIBRATE（system_grant，安装即授予，无需运行时申请）；
 * 2. 不得阻塞 UI：走 Promise 异步调用，失败只记 debug 日志；
 * 3. 无马达设备（如部分平板）或系统关闭触感反馈时必须静默降级，绝不向上抛异常。
 */
export function tapHaptic(): void {
  try {
    const effect: vibrator.VibrateTime = { type: 'time', duration: 15 };
    const attribute: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };
    vibrator.startVibration(effect, attribute).catch((err: Error): void => {
      hilog.debug(DOMAIN, TAG, 'vibration skipped: %{public}s', err.message);
    });
  } catch (err) {
    hilog.debug(DOMAIN, TAG, 'vibrator unavailable: %{public}s', (err as Error).message);
  }
}
