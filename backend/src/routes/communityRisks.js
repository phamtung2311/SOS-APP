import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createCommunityRiskRateLimit } from '../middleware/rateLimit.js';

export const VALID_RISK_CATEGORIES = new Set([
  'flood',
  'poor_lighting',
  'accident',
  'theft_robbery',
  'roadblock',
  'other',
]);

export const VALID_RISK_SEVERITIES = new Set([
  'LOW',
  'MEDIUM',
  'HIGH',
  'CRITICAL',
]);

export const VALID_RISK_REVIEW_STATUSES = new Set([
  'approved',
  'rejected',
  'revoked',
]);

export const VALID_RISK_FILTER_STATUSES = new Set([
  'all',
  'pending',
  'approved',
  'rejected',
  'revoked',
  'expired',
]);

/**
 * Loại bỏ toàn bộ thẻ `<script>`, `<style>`, thẻ HTML và ký tự điều khiển để chống Stored XSS.
 */
export function sanitizeRiskText(raw, maxLen) {
  if (typeof raw !== 'string') return '';
  return raw
    .replace(/<script\b[^<]*(?:(?!<\/script>)<[^<]*)*<\/script>/gi, '')
    .replace(/<style\b[^<]*(?:(?!<\/style>)<[^<]*)*<\/style>/gi, '')
    .replace(/<[^>]*>/g, '')
    .replace(/[<>]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, maxLen);
}

function parseOptionalBound(raw, min, max, fieldName) {
  if (raw === undefined || raw === null || raw === '') return null;
  const num = Number(raw);
  if (!Number.isFinite(num) || num < min || num > max) {
    throw httpError(400, 'BAD_REQUEST', `Invalid bounding box parameter: ${fieldName}`);
  }
  return num;
}

export function createCommunityRisksRouter({
  repos,
  realtime = null,
  telemetry = null,
  enableRateLimit = true,
  communityRiskRateLimitOptions,
} = {}) {
  const router = Router();
  const submitLimiter = createCommunityRiskRateLimit({
    ...communityRiskRateLimitOptions,
    telemetry,
  });
  const postMiddlewares = enableRateLimit ? [submitLimiter] : [];

  router.post('/', ...postMiddlewares, async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const category = String(body.category ?? '').trim().toLowerCase();
      if (!VALID_RISK_CATEGORIES.has(category)) {
        return next(
          httpError(
            400,
            'BAD_REQUEST',
            'category must be one of: flood, poor_lighting, accident, theft_robbery, roadblock, other',
          ),
        );
      }

      const severity = String(body.severity ?? 'MEDIUM').trim().toUpperCase();
      if (!VALID_RISK_SEVERITIES.has(severity)) {
        return next(
          httpError(400, 'BAD_REQUEST', 'severity must be LOW, MEDIUM, HIGH, or CRITICAL'),
        );
      }

      const title = sanitizeRiskText(body.title, 120);
      if (title.length < 3) {
        return next(
          httpError(400, 'BAD_REQUEST', 'title must be at least 3 characters after sanitization'),
        );
      }
      const description = sanitizeRiskText(body.description ?? '', 400);

      const lat = Number(body.lat);
      const lng = Number(body.lng);
      if (
        !Number.isFinite(lat) ||
        !Number.isFinite(lng) ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180
      ) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid lat (-90..90) and lng (-180..180) are required'));
      }

      const rawRadius = body.radiusMeters ?? 250;
      const radiusMeters = Math.round(Number(rawRadius));
      if (!Number.isFinite(radiusMeters) || radiusMeters < 50 || radiusMeters > 2000) {
        return next(
          httpError(400, 'BAD_REQUEST', 'radiusMeters must be between 50 and 2000'),
        );
      }

      const rawTtlDays = body.ttlDays ?? 7;
      const ttlDays = Math.round(Number(rawTtlDays));
      if (!Number.isFinite(ttlDays) || ttlDays < 1 || ttlDays > 30) {
        return next(httpError(400, 'BAD_REQUEST', 'ttlDays must be between 1 and 30'));
      }
      const expiresAt = new Date(Date.now() + ttlDays * 24 * 60 * 60 * 1000).toISOString();

      const report = await repos.communityRisks.create({
        id: `risk_${crypto.randomUUID()}`,
        reporterUid: req.uid,
        category,
        severity,
        title,
        description,
        lat,
        lng,
        radiusMeters,
        expiresAt,
      });

      // Thông báo realtime cho Mini-SOC kiểm duyệt chống spam / Map Poisoning
      realtime?.emitToSoc?.('soc:community_risk_pending', report);

      res.status(201).json({ report });
    } catch (err) {
      next(err);
    }
  });

  // Lấy danh sách điểm rủi ro công cộng đã được Admin duyệt & còn hiệu lực (ẨN DANH người báo cáo)
  router.get('/', async (req, res, next) => {
    try {
      const minLat = parseOptionalBound(req.query.minLat, -90, 90, 'minLat');
      const maxLat = parseOptionalBound(req.query.maxLat, -90, 90, 'maxLat');
      const minLng = parseOptionalBound(req.query.minLng, -180, 180, 'minLng');
      const maxLng = parseOptionalBound(req.query.maxLng, -180, 180, 'maxLng');
      if (minLat !== null && maxLat !== null && minLat > maxLat) {
        return next(httpError(400, 'BAD_REQUEST', 'minLat cannot exceed maxLat'));
      }
      if (minLng !== null && maxLng !== null && minLng > maxLng) {
        return next(httpError(400, 'BAD_REQUEST', 'minLng cannot exceed maxLng'));
      }
      const limit = Number(req.query.limit ?? 200);
      const rawRisks = await repos.communityRisks.listApprovedActive({
        minLat,
        maxLat,
        minLng,
        maxLng,
        limit,
      });

      // Phòng thủ chiều sâu: luôn ép projection công khai không chứa reporterUid/email
      const risks = rawRisks.map((r) => ({
        id: r.id,
        category: r.category,
        severity: r.severity,
        title: r.title,
        description: r.description,
        lat: r.lat,
        lng: r.lng,
        radiusMeters: r.radiusMeters,
        expiresAt: r.expiresAt,
        createdAt: r.createdAt,
      }));
      res.json({ risks });
    } catch (err) {
      next(err);
    }
  });

  router.get('/mine', async (req, res, next) => {
    try {
      const limit = Number(req.query.limit ?? 100);
      const reports = await repos.communityRisks.listByReporter(req.uid, { limit });
      res.json({ reports });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
