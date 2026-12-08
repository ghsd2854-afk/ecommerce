<?php

namespace Tests\Feature;

use Illuminate\Support\Facades\Mail;
use Modules\Notifications\Listeners\SendOrderConfirmationEmail;
use Modules\Notifications\Listeners\SendOrderStatusEmail;
use Modules\Notifications\Mail\OrderPlacedMail;
use Modules\Notifications\Mail\OrderStatusMail;
use Modules\Notifications\Support\IdempotentSender;
use Modules\Orders\Events\OrderPlaced;
use Modules\Orders\Events\OrderStatusChanged;
use RuntimeException;

/**
 * Requirement 5: with several workers a message can be delivered more than once
 * (a worker dies before confirming it). The same e-mail must still be sent only once.
 */
class MailIdempotencyTest extends FeatureTestCase
{
    public function test_the_same_confirmation_delivered_twice_is_sent_once(): void
    {
        Mail::fake();
        $listener = app(SendOrderConfirmationEmail::class);
        $event = new OrderPlaced(501, $this->customer->id, 'Test Customer');

        $listener->handle($event);
        $listener->handle($event); // the same message again (redelivery or a second worker)

        Mail::assertSent(OrderPlacedMail::class, 1);
    }

    public function test_confirmations_of_different_orders_are_all_sent(): void
    {
        Mail::fake();
        $listener = app(SendOrderConfirmationEmail::class);

        $listener->handle(new OrderPlaced(601, $this->customer->id, 'Test Customer'));
        $listener->handle(new OrderPlaced(602, $this->customer->id, 'Test Customer'));

        Mail::assertSent(OrderPlacedMail::class, 2);
    }

    public function test_the_same_status_twice_is_sent_once_but_a_new_status_is_sent(): void
    {
        Mail::fake();
        $listener = app(SendOrderStatusEmail::class);

        $listener->handle(new OrderStatusChanged(701, $this->customer->id, 'confirmed'));
        $listener->handle(new OrderStatusChanged(701, $this->customer->id, 'confirmed')); // duplicate
        $listener->handle(new OrderStatusChanged(701, $this->customer->id, 'shipped'));   // a real change

        Mail::assertSent(OrderStatusMail::class, 2);
    }

    public function test_a_failed_sending_is_not_remembered_so_the_retry_can_send_it(): void
    {
        $sender = app(IdempotentSender::class);
        $sentCount = 0;

        try {
            $sender->run('retry-key', function () {
                throw new RuntimeException('SMTP is down');
            });
            $this->fail('the failure must reach the queue so that it retries');
        } catch (RuntimeException) {
            // expected: the queue would now retry
        }

        $retry = $sender->run('retry-key', function () use (&$sentCount) {
            $sentCount++;
        });
        $again = $sender->run('retry-key', function () use (&$sentCount) {
            $sentCount++;
        });

        $this->assertTrue($retry, 'the retry sends the e-mail');
        $this->assertFalse($again, 'the next delivery is a duplicate');
        $this->assertSame(1, $sentCount);
    }
}
