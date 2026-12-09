import { Router } from 'express';

export function createHealthRouter({ repos }) {
  const router = Router();
  router.get('/health', async (req, res, next) => {
    try {
      await repos.users.ping();
      res.json({ ok: true, database: 'up' });
    } catch (error) {
      next(error);
    }
  });
  return router;
}
