export function httpError(statusCode, code, message) {
  const error = new Error(message);
  error.statusCode = statusCode;
  error.code = code;
  return error;
}

export function errorHandler(error, req, res, next) {
  if (res.headersSent) return next(error);
  const status = Number.isInteger(error.statusCode) ? error.statusCode : 500;
  res.status(status).json({
    error: status === 500 ? 'INTERNAL_ERROR' : (error.code ?? 'REQUEST_ERROR'),
    message: status === 500 ? 'Internal server error' : error.message,
  });
}
