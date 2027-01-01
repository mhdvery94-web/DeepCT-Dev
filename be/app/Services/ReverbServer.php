<?php

namespace App\Services;

use Laravel\Reverb\Contracts\Connection;
use Laravel\Reverb\Protocols\Pusher\Exceptions\InvalidOrigin;
use Laravel\Reverb\Protocols\Pusher\Server;

class ReverbServer extends Server
{
    protected function verifyOrigin(Connection $connection): void
    {
        // Native Android clients have no browser Origin. Private channel
        // subscriptions still require Laravel's authenticated signature.
        $origin = $connection->origin();
        if ($origin !== null && ! in_array($origin, config('cors.allowed_origins'), true)) {
            throw new InvalidOrigin;
        }
    }
}
