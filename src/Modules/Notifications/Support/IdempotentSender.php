<?php

namespace Modules\Notifications\Support;

use Closure;
use Illuminate\Support\Facades\Cache;
final class IdempotentSender
{

    private const SENT_DAYS = 1;
    private const LOCK_SECONDS = 60;
    private const WAIT_SECONDS = 15;

    public function run(string $key, Closure $send): bool
    {
        $sentKey = "mail-sent:{$key}";

        if (Cache::has($sentKey)) {
            return false;
        }

        return Cache::lock("mail-lock:{$key}", self::LOCK_SECONDS)
            ->block(self::WAIT_SECONDS, function () use ($sentKey, $send): bool {
                if (Cache::has($sentKey)) { 
                    return false;
                }

                $send();

                Cache::put($sentKey, now()->toIso8601String(), now()->addDays(self::SENT_DAYS));

                return true;
            });
    }
}
