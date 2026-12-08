<?php

namespace Modules\Notifications\Listeners;

use Closure;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Queue\InteractsWithQueue;
use Illuminate\Support\Facades\Log;
use Modules\Notifications\Support\IdempotentSender;
use RuntimeException;

/**
 * Base of the e-mail listeners. "ShouldQueue" = Laravel does not run the listener during the
 * request: it puts a message in RabbitMQ and the worker runs it later.
 */
abstract class QueuedMailListener implements ShouldQueue
{
    use InteractsWithQueue;

    /** Attempts before the message is given up (RabbitMQ then moves it to the dead-letter queue). */
    public int $tries = 3;

    /** Seconds to wait before attempt 2 and before attempt 3. */
    public function backoff(): array
    {
        return [10, 30];
    }

    /**
     * Requirement 5: sends the e-mail unless this key was already sent (see IdempotentSender).
     * The key says WHICH e-mail it is, e.g. "order-placed:501".
     */
    protected function sendOnce(string $key, Closure $send): void
    {
        if (! app(IdempotentSender::class)->run($key, $send)) {
            Log::info("E-mail '{$key}' was already sent: duplicate skipped.");
        }
    }

    /** DEMO ONLY: SIMULATE_MAIL_FAILURE=true makes every attempt fail. */
    protected function failIfSimulated(): void
    {
        if (config('notifications.simulate_mail_failure') && app()->environment('local')) {
            throw new RuntimeException('Simulated e-mail service failure.');
        }
    }
}
