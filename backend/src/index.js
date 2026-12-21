require('dotenv').config();
const express = require('express');
const cors = require('cors');
const postRoutes = require('./routes/posts');
const commentRoutes = require('./routes/comments');
const db = require('./db');
const { metricsMiddleware, registerPoolMetrics, startMetricsServer } = require('./metrics');

const app = express();
const PORT = process.env.PORT || 5000;
const METRICS_PORT = process.env.METRICS_PORT || 9464;

// Middleware
app.use(metricsMiddleware);
app.use(cors());
app.use(express.json());

// Health check
app.get('/api/health', (req, res) => {
  res.json({ status: 'ok', message: 'Jerney API is vibing ✨' });
});

// Readiness: the pod only takes traffic while it can reach the database.
// Liveness stays on /api/health, so a DB outage does not restart every backend pod.
app.get('/api/ready', async (req, res) => {
  try {
    await db.pool.query('SELECT 1');
    res.json({ status: 'ready' });
  } catch (err) {
    console.error('Readiness check failed:', err.message);
    res.status(503).json({ status: 'not ready' });
  }
});

// Dev-only crash endpoint, used to test the crash-loop alert. It is not registered at all
// unless ENABLE_CRASH_ENDPOINT is exactly "true". Never turn it on outside the dev cluster.
if (process.env.ENABLE_CRASH_ENDPOINT === 'true') {
  console.warn('⚠️  ENABLE_CRASH_ENDPOINT=true: POST /api/debug/crash exits the process (dev only)');
  app.post('/api/debug/crash', (req, res) => {
    console.error('💥 /api/debug/crash called: exiting with code 1');
    res.status(202).json({ status: 'crashing' });
    setTimeout(() => process.exit(1), 100);
  });
}

// Routes
app.use('/api/posts', postRoutes);
app.use('/api/comments', commentRoutes);

// Initialize database and start server
async function start() {
  try {
    await db.initDB();
    registerPoolMetrics(db.pool);
    startMetricsServer(METRICS_PORT);
    app.listen(PORT, '0.0.0.0', () => {
      console.log(`🚀 Jerney backend running on port ${PORT}`);
    });
  } catch (err) {
    console.error('Failed to start server:', err);
    process.exit(1);
  }
}

start();
