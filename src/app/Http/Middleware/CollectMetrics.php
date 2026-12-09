<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Prometheus\CollectorRegistry;
use Symfony\Component\HttpFoundation\Response;

class CollectMetrics
{
    public function __construct(private readonly CollectorRegistry $registry)
    {
    }

    public function handle(Request $request, Closure $next): Response
    {
        if ($request->is('metrics')) {
            return $next($request);
        }

        $start = hrtime(true);

        $response = $next($request);

        try {
            $seconds = (hrtime(true) - $start) / 1e9;
            $server = gethostname() ?: 'unknown';
            $route = $request->route()?->uri() ?? 'unmatched';

            $this->registry
                ->getOrRegisterCounter('shop', 'http_requests_total', 'Total HTTP requests', ['server', 'method', 'route', 'status'])
                ->inc([$server, $request->method(), $route, (string) $response->getStatusCode()]);

            $this->registry
                ->getOrRegisterHistogram('shop', 'http_request_duration_seconds', 'HTTP request duration in seconds', ['server', 'route'], [0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5])
                ->observe($seconds, [$server, $route]);
        } catch (\Throwable $e) {
            report($e);
        }

        return $response;
    }
}
