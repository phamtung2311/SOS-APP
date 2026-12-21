import { httpError } from './errorHandler.js';

/**
 * Middleware phân quyền theo vai trò (RBAC).
 * Yêu cầu middleware xác thực (authMiddleware) chạy trước để nạp `req.user.role`.
 */
export function requireRole(...allowedRoles) {
  const allowed = new Set(allowedRoles);
  return function rbacMiddleware(req, res, next) {
    const role = req.user?.role ?? req.role ?? 'user';
    if (!allowed.has(role)) {
      return next(
        httpError(
          403,
          'FORBIDDEN_ROLE',
          'Insufficient role permissions to access this resource',
        ),
      );
    }
    return next();
  };
}
