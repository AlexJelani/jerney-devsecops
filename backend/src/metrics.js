const http = require('node:http');
const client = require('prom-client');

// Prometheus metrics for the Jerney API.
//
// They are served on their own port (METRICS_PORT, default 9464), not on the API port, so
// they are never reachable through Nginx (which only proxies /api/) and the port is never
// published to the host. Docker networks cannot filter by port, so in Compose any container
// sharing a network with the backend can still read them; in Kubernetes a NetworkPolicy can
// allow this port from Prometheus only.

const register = new client.Registry();
register.setDefaultLabels({ service: 'jerney-backend' });

// Process and Node.js runtime metrics: CPU, memory, heap, event loop lag, GC.
client.collectDefaultMetrics({ register });

const httpRequestDuration = new client.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Duration of HTTP requests to the API, in seconds',
  labelNames: ['method', 'route', 'status_code'],
  buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5],
  registers: [register],
});

// Label requests with the route pattern (/api/posts/:id), never the raw URL, so post ids
// and scanner noise cannot create an unbounded number of time series.
function routeLabel(req) {
  if (req.route && req.route.path) {
    const route = `${req.baseUrl || ''}${req.route.path}`;
    return route.length > 1 ? route.replace(/\/$/, '') : route;
  }
  return 'unmatched';
}

function metricsMiddleware(req, res, next) {
  const end = httpRequestDuration.startTimer();
  res.on('finish', () => {
    end({ method: req.method, route: routeLabel(req), status_code: String(res.statusCode) });
  });
  next();
}

// Database connection pool usage, read from the pg Pool when Prometheus scrapes.
function registerPoolMetrics(pool) {
  return new client.Gauge({
    name: 'jerney_db_pool_connections',
    help: 'PostgreSQL pool connections by state',
    labelNames: ['state'],
    registers: [register],
    collect() {
      this.set({ state: 'total' }, pool.totalCount);
      this.set({ state: 'idle' }, pool.idleCount);
      this.set({ state: 'waiting' }, pool.waitingCount);
    },
  });
}

// A bare node:http server: it answers GET /metrics and nothing else, sends no framework
// headers (such as X-Powered-By) and pulls in no middleware.
function startMetricsServer(port) {
  const server = http.createServer(async (req, res) => {
    if (req.method !== 'GET' || req.url !== '/metrics') {
      res.writeHead(404).end();
      return;
    }
    try {
      const body = await register.metrics();
      res.writeHead(200, { 'Content-Type': register.contentType }).end(body);
    } catch (err) {
      console.error('Failed to collect metrics:', err);
      res.writeHead(500).end();
    }
  });

  return server.listen(port, '0.0.0.0', () => {
    console.log(`📈 Metrics on port ${port} at /metrics`);
  });
}

module.exports = { metricsMiddleware, registerPoolMetrics, startMetricsServer };
