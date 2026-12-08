<?php

namespace Modules\Orders\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcast;

/**
 * Published by the Orders module when an admin changes an order's status.
 * Also broadcast over WebSocket to the owner of the order (and only to him).
 */
final class OrderStatusChanged extends \Symfony\Component\HttpFoundation\Request implements ShouldBroadcast
{
    public function __construct(
        public readonly int $orderId,
        public readonly int $userId,
        public readonly string $status,
    ) {
    }

    /** Requirement 4: only the owner of the order may join this channel (see OrdersServiceProvider::boot). */
    public function broadcastOn(): array
    {
        return [new PrivateChannel('orders.'.$this->orderId)];
    }

    public function broadcastAs(): string
    {
        return 'order.status';
    }

    public function broadcastWith(): array
    {
        return [
            'order_id' => $this->orderId,
            'status' => $this->status,
        ];
    }
}
