<?php

namespace App\Console\Commands;

use Illuminate\Console\Command;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Str;
use Modules\Notifications\Support\IdempotentSender;

class RealMailIdempotencyProbe extends Command
{
    protected $signature = 'shop:mail-smtp-probe
                            {recipient}
                            {--keys=10}
                            {--copies=3}
                            {--batch=}';

    protected $description = 'Test real SMTP email idempotency across RabbitMQ workers';

    public function handle(): int
    {
        $recipient = (string) $this->argument('recipient');
        $keys = (int) $this->option('keys');
        $copies = (int) $this->option('copies');

        if (!filter_var($recipient, FILTER_VALIDATE_EMAIL)) {
            $this->error('Invalid recipient email.');
            return self::FAILURE;
        }

        if ($keys < 1 || $keys > 20 || $copies < 1 || $copies > 5) {
            $this->error('Allowed keys: 1-20, copies: 1-5.');
            return self::FAILURE;
        }

        $batch = $this->option('batch') ?: (string) Str::uuid();
        $queue = config('queue.connections.rabbitmq.queue');

        if (!$queue) {
            $this->error('RabbitMQ queue is not configured.');
            return self::FAILURE;
        }

        for ($keyNumber = 1; $keyNumber <= $keys; $keyNumber++) {
            for ($copy = 1; $copy <= $copies; $copy++) {
                dispatch(static function () use ($batch, $keyNumber, $recipient): void {
                    $key = "real-smtp:{$batch}:{$keyNumber}";

                    $sent = app(IdempotentSender::class)->run(
                        $key,
                        static function () use ($batch, $keyNumber, $recipient): void {
                            Mail::raw(
                                "Real SMTP idempotency test\nBatch: {$batch}\nUnique key: {$keyNumber}",
                                static function ($message) use ($recipient, $batch, $keyNumber): void {
                                    $message->to($recipient)
                                        ->subject("SMTP Idempotency Test {$batch} - Key {$keyNumber}");
                                }
                            );
                        }
                    );

                    Log::info('REALMAILPROBE', [
                        'batch' => $batch,
                        'key' => $keyNumber,
                        'result' => $sent ? 'SENT' : 'SKIPPED',
                        'worker' => gethostname(),
                    ]);
                })->onConnection('rabbitmq')->onQueue($queue);
            }
        }

        $this->info("Batch: {$batch}");
        $this->info("Dispatched: " . ($keys * $copies) . " jobs");
        $this->info("Expected real emails: {$keys}");

        return self::SUCCESS;
    }
}
