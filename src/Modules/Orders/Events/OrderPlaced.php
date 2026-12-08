<?php

namespace Modules\Orders\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcast;
use Modules\Orders\Models\Order;

/**
 * Published by the Orders module after an order is saved.
 * Orders does not know who listens: the Notifications module (e-mail + in-app notifications)
 * and, through WebSocket (ShouldBroadcast), the admin dashboard.
 */
final class OrderPlaced extends \Symfony\Component\HttpFoundation\Request implements ShouldBroadcast
{
    public function __construct(
        public readonly int $orderId,
        public readonly int $userId,
        public readonly string $customerName,
    ) {
    }

    /** Requirement 4: only admins may join this channel (see OrdersServiceProvider::boot). */
    public function broadcastOn(): array
    {
        return [new PrivateChannel('admin.orders')];
    }

    public function broadcastAs(): string
    {
        return 'order.placed';
    }

    /** What the browser receives: just enough to show the new order. Nothing sensitive. */
    public function broadcastWith(): array
    {
        return [
            'order_id' => $this->orderId,
            'customer' => $this->customerName,
            'status' => Order::STATUS_PENDING,
        ];
    }
}
