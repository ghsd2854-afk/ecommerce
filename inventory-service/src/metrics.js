'use strict';

const http = require('http');

const BUCKETS = [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5];

const counters = new Map();
const histograms = new Map();

function observe(rpc, code, seconds) {
  const key = `${rpc}|${code}`;
  counters.set(key, (counters.get(key) || 0) + 1);

  let h = histograms.get(rpc);
  if (!h) {
    h = { counts: new Array(BUCKETS.length).fill(0), sum: 0, count: 0 };
    histograms.set(rpc, h);
  }
  BUCKETS.forEach((le, i) => { if (seconds <= le) h.counts[i] += 1; });
  h.sum += seconds;
  h.count += 1;
}

function render() {
  const out = [];
  out.push('# HELP inventory_grpc_requests_total Total gRPC calls handled by the inventory service');
  out.push('# TYPE inventory_grpc_requests_total counter');
  for (const [key, value] of counters) {
    const [rpc, code] = key.split('|');
    out.push(`inventory_grpc_requests_total{rpc="${rpc}",code="${code}"} ${value}`);
  }

  out.push('# HELP inventory_grpc_request_duration_seconds gRPC call duration in seconds');
  out.push('# TYPE inventory_grpc_request_duration_seconds histogram');
  for (const [rpc, h] of histograms) {
    BUCKETS.forEach((le, i) => {
      out.push(`inventory_grpc_request_duration_seconds_bucket{rpc="${rpc}",le="${le}"} ${h.counts[i]}`);
    });
    out.push(`inventory_grpc_request_duration_seconds_bucket{rpc="${rpc}",le="+Inf"} ${h.count}`);
    out.push(`inventory_grpc_request_duration_seconds_sum{rpc="${rpc}"} ${h.sum}`);
    out.push(`inventory_grpc_request_duration_seconds_count{rpc="${rpc}"} ${h.count}`);
  }

  out.push('# HELP inventory_process_uptime_seconds Seconds since the inventory service started');
  out.push('# TYPE inventory_process_uptime_seconds gauge');
  out.push(`inventory_process_uptime_seconds ${process.uptime()}`);

  return `${out.join('\n')}\n`;
}

function start(port) {
  const server = http.createServer((req, res) => {
    if (req.method === 'GET' && req.url === '/metrics') {
      res.writeHead(200, { 'Content-Type': 'text/plain; version=0.0.4; charset=utf-8' });
      return res.end(render());
    }
    res.writeHead(404);
    res.end();
  });
  server.listen(port, '0.0.0.0');
  return server;
}

module.exports = { observe, start, render };