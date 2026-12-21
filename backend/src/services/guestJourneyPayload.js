import crypto from 'node:crypto';

export const SHARE_CODE_RE = /^\d{6}$/;

export function hashShareCode(shareCode) {
  return crypto.createHash('sha256').update(String(shareCode)).digest('hex');
}

/**
 * Builds a strict Least-Privilege + Zero-Knowledge response for public guest tracking.
 * Never exposes shareCodeHash, userId, email, phone, plaintext destinationName, or recipientKeys.
 */
export function buildPublicGuestJourneyResponse({
  journey,
  ownerDisplayName = null,
  batteryLevel = null,
  hasActiveSos = false,
  isExpired = false,
}) {
  if (!journey) return null;

  const effectiveStatus =
    isExpired && journey.status === 'active' ? 'expired' : (journey.status ?? 'active');

  const safeOwnerName =
    typeof ownerDisplayName === 'string' && ownerDisplayName.trim()
      ? ownerDisplayName.trim()
      : 'Người thân';

  if (effectiveStatus !== 'active') {
    return {
      journeyId: journey.journeyId,
      status: effectiveStatus,
      ownerDisplayName: safeOwnerName,
      startedAt: journey.startTime ?? journey.createdAt ?? null,
      expiresAt: journey.expiresAt ?? null,
      endedAt:
        journey.completedAt ??
        journey.cancelledAt ??
        (effectiveStatus === 'expired' ? journey.expiresAt : null) ??
        journey.updatedAt ??
        null,
      updatedAt: journey.updatedAt ?? null,
    };
  }

  return {
    journeyId: journey.journeyId,
    status: 'active',
    ownerDisplayName: safeOwnerName,
    startedAt: journey.startTime ?? journey.createdAt ?? null,
    expiresAt: journey.expiresAt ?? null,
    updatedAt: journey.updatedAt ?? null,
    estimatedArrival: journey.estimatedArrival ?? null,
    waypointCount: journey.waypointCount ?? 0,
    encryptedDestination: journey.encryptedDestination ?? null,
    encryptedWaypoints: journey.encryptedWaypoints ?? null,
    encryptedCurrentLocation: journey.encryptedLatestLocation ?? null,
    nonce: journey.nonce ?? null,
    mac: journey.mac ?? null,
    batteryLevel: batteryLevel ?? null,
    hasActiveSos: Boolean(hasActiveSos),
  };
}
