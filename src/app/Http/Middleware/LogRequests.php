<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Log;
use Symfony\Component\HttpFoundation\Response;

class LogRequests
{
    public function handle(Request $request, Closure $next): Response
    {
        if ($request->is('metrics')) {
            return $next($request);
        }

        $start = hrtime(true);

        $response = $next($request);

        try {
            Log::info('http_request', [
                'method' => $request->method(),
                'path' => '/'.$request->path(),
                'status' => $response->getStatusCode(),
                'duration_ms' => round((hrtime(true) - $start) / 1e6, 1),
                'user_id' => $request->user()?->id,
                'correlation_id' => $request->attributes->get('correlation_id'),
            ]);
        } catch (\Throwable $e) {
            error_log('LogRequests failed: '.$e::class.': '.$e->getMessage());
        }

        return $response;
    }
}
