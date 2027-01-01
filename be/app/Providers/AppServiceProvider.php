<?php

namespace App\Providers;

use Illuminate\Cache\RateLimiting\Limit;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\RateLimiter;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    /**
     * Register any application services.
     */
    public function register(): void
    {
        $this->app->bind(\Laravel\Reverb\Protocols\Pusher\Server::class, \App\Services\ReverbServer::class);
    }

    /**
     * Bootstrap any application services.
     */
    public function boot(): void
    {
        // Public forms: five attempts, then a cooldown, each with its own count.
        foreach (['login' => 1, 'register' => 1, 'recovery' => 10, 'support' => 10] as $name => $minutes) {
            RateLimiter::for($name, fn (Request $request) => Limit::perMinutes($minutes, 5)
                ->by(self::clientNetwork((string) $request->ip())));
        }
    }

    /**
     * Who is being counted. An IPv6 subscriber is handed a whole /64, so each
     * single address in it must not come with a fresh allowance.
     */
    private static function clientNetwork(string $ip): string
    {
        $packed = filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_IPV6) ? inet_pton($ip) : false;

        // IPv4, including IPv4 written as ::ffff:a.b.c.d, is counted whole.
        if ($packed === false || str_starts_with($packed, str_repeat("\0", 10)."\xff\xff")) {
            return $ip;
        }

        return inet_ntop(substr($packed, 0, 8).str_repeat("\0", 8)).'/64';
    }
}
