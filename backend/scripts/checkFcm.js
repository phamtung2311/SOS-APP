import { randomUUID } from 'node:crypto';
import { getMessaging } from 'firebase-admin/messaging';
import { ensureFirebaseAdmin } from '../src/middleware/auth.js';
import { createFcmService } from '../src/services/fcmService.js';

// Never use a real registration token or subscribe a device to the probe.
if (process.env.FCM_DRY_RUN !== 'true' || !ensureFirebaseAdmin()) {
  console.error('Requires FCM_DRY_RUN=true and Firebase Admin credentials.');
  process.exitCode = 1;
} else {
  try {
    const service = createFcmService();
    const result = await service.sendChatNotification({ tokens: ['probe-only'] });
    if (result.reason !== 'fcm_dry_run') throw new Error('Delivery guard failed');
    await getMessaging().send({
      topic: 'config-check-' + randomUUID(),
      data: { type: 'config_check' },
    }, true);
    console.log('FCM validation passed. Device delivery disabled.');
  } catch (error) {
    console.error('FCM validation failed', error?.code ?? 'unknown');
    process.exitCode = 1;
  }
}
