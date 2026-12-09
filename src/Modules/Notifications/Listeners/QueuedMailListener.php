<?php

namespace Modules\Notifications\Listeners;

use Closure;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Queue\InteractsWithQueue;
use Illuminate\Support\Facades\Log;
use Modules\Notifications\Support\IdempotentSender;
use RuntimeException;

abstract class QueuedMailListener implements ShouldQueue
{
    use InteractsWithQueue;

    public int $tries = 3;


    public function backoff(): array
    {
        return [10, 30];
    }


    protected function sendOnce(string $key, Closure $send): void
    {
        if (! app(IdempotentSender::class)->run($key, $send)) {
            Log::info("E-mail '{$key}' was already sent: duplicate skipped.");
        }
    }


    protected function failIfSimulated(): void
    {
        if (config('notifications.simulate_mail_failure') && app()->environment('local')) {
            throw new RuntimeException('Simulated e-mail service failure.');
        }
    }
}
