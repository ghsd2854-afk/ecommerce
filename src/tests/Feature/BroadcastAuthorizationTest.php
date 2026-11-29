<?php

namespace Tests\Feature;

class BroadcastAuthorizationTest extends FeatureTestCase
{
    private function authorizeChannel($user, string $channel)
    {
        return $this->actingAs($user, 'api')->postJson(
            '/api/v1/broadcasting/auth',
            [
                'socket_id' => '1234.1234',
                'channel_name' => $channel,
            ]
        );
    }

    public function test_customer_can_subscribe_to_own_order_channel(): void
    {
        $order = $this->orderOf($this->customer);

        $this->authorizeChannel(
            $this->customer,
            'private-orders.'.$order->id
        )->assertOk();
    }

    public function test_customer_cannot_subscribe_to_another_customers_order_channel(): void
    {
        $order = $this->orderOf($this->customer2);

        $this->authorizeChannel(
            $this->customer,
            'private-orders.'.$order->id
        )->assertForbidden();
    }

    public function test_only_admin_can_subscribe_to_admin_orders_channel(): void
    {
        $this->authorizeChannel(
            $this->admin,
            'private-admin.orders'
        )->assertOk();

        $this->authorizeChannel(
            $this->customer,
            'private-admin.orders'
        )->assertForbidden();
    }

    public function test_unauthenticated_user_cannot_authorize_channel(): void
    {
        $this->postJson('/api/v1/broadcasting/auth', [
            'socket_id' => '1234.1234',
            'channel_name' => 'private-admin.orders',
        ])->assertUnauthorized();
    }
}
