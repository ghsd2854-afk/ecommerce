<?php

namespace Modules\Notifications\Support;

use Closure;
use Illuminate\Support\Facades\Cache;

/**
 * Requirement 5: "the same e-mail is never sent twice".
 *
 * RabbitMQ delivers a message AT LEAST once: if a worker sends the e-mail and then dies before it
 * confirms the message, the message goes to another worker, which would send the e-mail again.
 * With several workers this is prevented with the shared Redis:
 *   1. a "sent" marker for the key: already sent -> do nothing.
 *   2. a lock per key: two workers that hold the same message at the same moment do not send in
 *      parallel; the second one waits, then sees the marker and skips.
 *   3. the marker is written ONLY AFTER the e-mail was sent. If sending fails nothing is recorded,
 *      so the queue's retry (tries = 3) can send it.
 *
 * Limit (it cannot be removed without a transactional outbox): if a worker dies in the few
 * milliseconds between the end of the sending and the writing of the marker, the e-mail can still
 * be sent twice. We choose "possibly twice" over "possibly never".
 */
final class IdempotentSender
{
    /** How long a key is remembered. It only has to be longer than the queue's retries. */
    private const SENT_DAYS = 1;

    /** The lock expires by itself if a worker dies while holding it (the queue timeout is 60 s). */
    private const LOCK_SECONDS = 60;

    /** How long a second worker waits for the first one before giving up (the queue retries it). */
    private const WAIT_SECONDS = 15;

    /**
     * @return bool true = the e-mail was sent now; false = skipped, it had already been sent
     */
    public function run(string $key, Closure $send): bool
    {
        $sentKey = "mail-sent:{$key}";

        if (Cache::has($sentKey)) {
            return false;
        }

        return Cache::lock("mail-lock:{$key}", self::LOCK_SECONDS)
            ->block(self::WAIT_SECONDS, function () use ($sentKey, $send): bool {
                if (Cache::has($sentKey)) { // the other worker finished while we were waiting
                    return false;
                }

                $send(); // if this throws, nothing is recorded and the retry can send it

                Cache::put($sentKey, now()->toIso8601String(), now()->addDays(self::SENT_DAYS));

                return true;
            });
    }
}
