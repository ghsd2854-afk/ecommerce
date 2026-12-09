<?php

namespace App\Console\Commands;

use Illuminate\Console\Command;

/**
 * Requirement 5: proves that several workers share ONE queue.
 * Puts N small test jobs in RabbitMQ (no e-mail is sent, nothing is saved). Each job writes a
 * line to the worker's output, so you can see which worker took it:
 *
 *   php artisan shop:queue-probe 30
 *   docker compose logs worker --tail 80
 */
class QueueProbe extends Command
{
    protected $signature = 'shop:queue-probe {count=30 : how many test jobs to send}';

    protected $description = 'Requirement 5: send N harmless test jobs to the queue to see how the workers share them';

    public function handle(): int
    {
        $count = max(1, (int) $this->argument('count'));
        $batch = date('His');

        for ($i = 1; $i <= $count; $i++) {
            dispatch(function () use ($i, $batch) {
                usleep(300000); // pretend the job takes 0.3 s, so the other workers get a turn
                fwrite(STDOUT, sprintf("PROBE batch=%s job=%d done-by=%s\n", $batch, $i, gethostname()));
            })->onConnection('rabbitmq')->onQueue(config('queue.connections.rabbitmq.queue'));
        }

        $this->info("Sent {$count} test jobs (batch {$batch}). Now run:  docker compose logs worker --tail 80");

        return self::SUCCESS;
    }
}
