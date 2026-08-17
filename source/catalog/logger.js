module.exports = function logger(service) {
  return (req, res, next) => {
    const t0 = Date.now();

    res.on('finish', () => {
      process.stdout.write(JSON.stringify({
        ts: new Date().toISOString(),
        app: service,
        method: req.method,
        path: req.originalUrl,
        status: res.statusCode,
        ms: Date.now() - t0
      }) + '\n');
    });

    next();
  };
};
