'use strict';

const os = require('os');

const SERVICE = process.env.SERVICE_NAME || 'shop-inventory';
const INSTANCE = os.hostname();

/** One JSON line per log, with the same fixed fields as the Laravel services. */
function write(level, message, fields = {}, correlationId = null) {
    const line = {
        time: new Date().toISOString().replace('Z', '+00:00'),
        level,
        service: SERVICE,
        instance: INSTANCE,
        correlation_id: correlationId,
        message,
    };
    // extra fields are added, but can never overwrite the fixed ones
    for (const [key, value] of Object.entries(fields)) {
        if (!(key in line)) line[key] = value;
    }
    const out = level === 'error' ? process.stderr : process.stdout;
    out.write(`${JSON.stringify(line)}\n`);
}

module.exports = {
    info: (message, fields, id) => write('info', message, fields, id),
    warning: (message, fields, id) => write('warning', message, fields, id),
    error: (message, fields, id) => write('error', message, fields, id),
};