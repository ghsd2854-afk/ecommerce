'use strict';

const path = require('path');
const grpc = require('@grpc/grpc-js');
const protoLoader = require('@grpc/proto-loader');
const { waitForDatabase, migrateAndSeed, pool } = require('./db');
const inventory = require('./inventory');
//===6===
const logger = require('./logger');
const metrics = require('./metrics');

// The same .proto file the Laravel app was generated from (mounted from /proto).
const PROTO_PATH = process.env.PROTO_PATH
  || path.resolve(__dirname, '../../proto/inventory/v1/inventory.proto');
const PORT = process.env.GRPC_PORT || '50051';

// Demo only: makes every call slow, to show what the app does when the service does not answer in time.
const SIMULATED_DELAY_MS = Number(process.env.SIMULATED_DELAY_MS || 0);

const packageDefinition = protoLoader.loadSync(PROTO_PATH, {
  keepCase: true,
  longs: Number,
  enums: String,
  defaults: true,
  oneofs: true,
});
const { inventory: { v1 } } = grpc.loadPackageDefinition(packageDefinition);

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** The correlation id sent by the caller in the gRPC metadata (null if missing or malformed). */
function readCorrelationId(call) {
  const value = String(call.metadata.get('x-correlation-id')[0] || '');
  return /^[A-Za-z0-9-]{8,64}$/.test(value) ? value : null;
}

/** Wraps a handler: optional delay, JSON logging with the correlation id, and mapping errors to gRPC status codes. */
function handler(name, fn) {
  return async (call, callback) => {
    const started = Date.now();
    const correlationId = readCorrelationId(call);
    const reservationId = call.request.reservation_id || undefined;
    const done = (code) => metrics.observe(name, code, (Date.now() - started) / 1000);
    try {
      if (SIMULATED_DELAY_MS > 0) {
        await sleep(SIMULATED_DELAY_MS);
      }
      if (call.cancelled) {
        logger.warning('grpc_skipped', { rpc: name, reason: 'caller already gave up (deadline exceeded)' }, correlationId);
        done('CANCELLED');
        return callback({ code: grpc.status.CANCELLED, details: 'Caller cancelled the request.' });
      }

      const response = await fn(call);
      logger.info('grpc_call', { rpc: name, reservation_id: reservationId, duration_ms: Date.now() - started }, correlationId);
      done('OK');
      callback(null, response);
    } catch (err) {
      if (err instanceof inventory.ValidationError) {
        logger.warning('grpc_invalid_argument', { rpc: name, error: err.message }, correlationId);
        done('INVALID_ARGUMENT');
        return callback({ code: grpc.status.INVALID_ARGUMENT, details: err.message });
      }
      logger.error('grpc_failed', { rpc: name, error: err.message, stack: err.stack }, correlationId);
      done('INTERNAL');
      callback({ code: grpc.status.INTERNAL, details: 'Inventory service internal error.' });
    }
  };
}

const service = {
  GetStock: handler('GetStock', async (call) => {
    const quantity = await inventory.getStock(call.request.product_id);
    return { product_id: call.request.product_id, available_quantity: quantity };
  }),

  ReserveStock: handler('ReserveStock', async (call) => {
    const { reservation_id: reservationId, items } = call.request;
    const result = await inventory.reserve(reservationId, items, () => call.cancelled);
    return { reservation_id: reservationId, ...result };
  }),

  ReleaseStock: handler('ReleaseStock', async (call) => {
    return inventory.release(call.request.reservation_id);
  }),
};

async function main() {
  await waitForDatabase();
  await migrateAndSeed();

  metrics.start(Number(process.env.METRICS_PORT || 9100));
  const server = new grpc.Server();
  server.addService(v1.InventoryService.service, service);

  server.bindAsync(`0.0.0.0:${PORT}`, grpc.ServerCredentials.createInsecure(), (err, port) => {
    if (err) {
      console.error('[grpc] failed to start:', err);
      process.exit(1);
    }
    console.log(`[grpc] inventory service listening on ${port}` +
      (SIMULATED_DELAY_MS ? ` (simulated delay ${SIMULATED_DELAY_MS}ms)` : ''));
  });

  const shutdown = () => {
    console.log('[grpc] shutting down...');
    server.tryShutdown(() => pool.end().finally(() => process.exit(0)));
  };
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
