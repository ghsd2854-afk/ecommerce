<?php

namespace App\Console\Commands;

use Illuminate\Console\Command;

/**
 * Requirement 5: proves that the e-mail protection works with SEVERAL workers.
 * For every key it puts the SAME job in RabbitMQ several times (like a message delivered twice),
 * and the three workers take them at the same time. Each job goes through the real
 * IdempotentSender, but the "sending" is only a short pause: NO e-mail is sent.
 * Expected: for every key exactly one job says SENT, the others say SKIPPED.
 *
 *   php artisan shop:mail-probe 10
 */
class MailIdempotencyProbe extends Command
{
    protected $signature = 'shop:mail-probe {keys=10 : how many different "e-mails"} {copies=3 : how many times each one is delivered}';

    protected $description = 'Requirement 5: deliver the same fake e-mail several times to the workers (no e-mail is sent)';

    public function handle(): int
    {
        $keys = max(1, (int) $this->argument('keys'));
        $copies = max(2, (int) $this->argument('copies'));
        $batch = date('His');

        for ($k = 1; $k <= $keys; $k++) {
            for ($c = 1; $c <= $copies; $c++) {
                dispatch(static function () use ($batch, $k) {
                    $sent = app(\Modules\Notifications\Support\IdempotentSender::class)
                        ->run("probe:{$batch}:{$k}", function () {
                            usleep(300000); // pretend the e-mail takes 0.3 s to send
                        });

                    fwrite(STDOUT, sprintf(
                        "MAILPROBE batch=%s key=%d result=%s worker=%s\n",
                        $batch, $k, $sent ? 'SENT' : 'SKIPPED', gethostname()
                    ));
                })->onConnection('rabbitmq')->onQueue(config('queue.connections.rabbitmq.queue'));
            }
        }

        $total = $keys * $copies;
        $this->info("Sent {$total} jobs ({$keys} keys x {$copies} copies) (batch {$batch}).");

        return self::SUCCESS;
    }
}
