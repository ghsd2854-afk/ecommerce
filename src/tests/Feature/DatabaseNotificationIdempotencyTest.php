<?php

namespace Tests\Feature;

use Modules\Notifications\Listeners\SendOrderPlacedNotifications;
use Modules\Notifications\Listeners\SendOrderStatusNotification;
use Modules\Orders\Events\OrderPlaced;
use Modules\Orders\Events\OrderStatusChanged;

class DatabaseNotificationIdempotencyTest extends FeatureTestCase
{
    public function test_duplicate_order_placed_event_creates_duplicate_notifications(): void
    {
        $listener = app(SendOrderPlacedNotifications::class);

        $event = new OrderPlaced(
            9001,
            $this->customer->id,
            'Test Customer'
        );

        $listener->handle($event);
        $listener->handle($event);

        $this->assertDatabaseCount('user_notifications', 4);
    }

    public function test_duplicate_order_status_event_creates_duplicate_notifications(): void
    {
        $listener = app(SendOrderStatusNotification::class);

        $event = new OrderStatusChanged(
            9002,
            $this->customer->id,
            'shipped'
        );

        $listener->handle($event);
        $listener->handle($event);

        $this->assertDatabaseCount('user_notifications', 2);
    }
}
