import { systemDateTime } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';

const FEEDBACK_INTERVAL_MS = 180;
let nextFeedbackAt = 0;

export function feedback(success: boolean): void {
  try {
    const now = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
    if (now < nextFeedbackAt) {
      return;
    }
    nextFeedbackAt = now + FEEDBACK_INTERVAL_MS;

    const notice = success ? vibrator.HapticFeedback.EFFECT_NOTICE_SUCCESS : vibrator.HapticFeedback.EFFECT_NOTICE_FAILURE;
    const effect: vibrator.VibratePreset = {
      type: 'preset',
      effectId: vibrator.isSupportEffectSync(notice) ? notice : vibrator.HapticFeedback.EFFECT_SOFT,
      intensity: 40
    };
    // Keep both presets subject to the system's touch feedback policy.
    vibrator.startVibration(effect, { usage: 'touch' }, () => {
      // Feedback is optional; ignore asynchronous device errors.
    });
  } catch {
    // Permission or hardware support may be unavailable.
  }
}
