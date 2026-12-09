<?php

namespace App\Logging;

use Illuminate\Support\Facades\Context;
use Monolog\Formatter\JsonFormatter;
use Monolog\LogRecord;

class JsonLogFormatter extends JsonFormatter
{
    /** Field names whose value is never written to the log. */
    private const SENSITIVE_KEY = '/(pass(word|wd)?|secret|token|authorization|api[_-]?key|cookie|credential|jwt)/i';

    /** Secrets that can hide inside free text (error messages, URLs, headers). */
    private const SECRET_PATTERNS = [
        '/Bearer\s+[A-Za-z0-9._~+\/=-]+/i' => 'Bearer [REDACTED]',
        '/eyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]*/' => '[REDACTED_JWT]',
        '/((?:password|passwd|secret|token|api[_-]?key)["\']?\s*[=:]\s*["\']?)[^\s,;&"\']+/i' => '$1[REDACTED]',
        '/(:\/\/[^\/\s:@]+:)[^@\s]+@/' => '$1[REDACTED]@',
    ];

    public function __construct()
    {
        // 4th argument: include the stack trace of exceptions (needed to trace a fault)
        parent::__construct(self::BATCH_MODE_JSON, true, false, true);
    }

    public function format(LogRecord $record): string
    {
        $line = [
            'time' => $record->datetime->format('Y-m-d\TH:i:s.vP'),
            'level' => strtolower($record->level->getName()),
            'service' => getenv('SERVICE_NAME') ?: 'shop-app',
            'instance' => gethostname() ?: 'unknown',
            'correlation_id' => $this->correlationId(),
            'message' => $record->message,
        ];

        foreach ($record->context as $key => $value) {
            $line[$key] ??= $value;
        }

        $data = $this->redact($this->normalize($line));

        return $this->toJson($data, true)."\n";
    }

    private function correlationId(): ?string
    {
        try {
            return Context::get('correlation_id');
        } catch (\Throwable) {
            return null;
        }
    }

    private function redact(mixed $value, ?string $key = null): mixed
    {
        if ($key !== null && preg_match(self::SENSITIVE_KEY, $key)) {
            return '[REDACTED]';
        }

        if (is_array($value)) {
            foreach ($value as $k => $v) {
                $value[$k] = $this->redact($v, is_string($k) ? $k : null);
            }

            return $value;
        }

        if (is_string($value)) {
            return preg_replace(array_keys(self::SECRET_PATTERNS), array_values(self::SECRET_PATTERNS), $value) ?? $value;
        }

        return $value;
    }
}
