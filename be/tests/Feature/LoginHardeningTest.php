<?php

namespace Tests\Feature;

use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/**
 * What a stranger can learn or repeat at the sign-in form.
 */
class LoginHardeningTest extends TestCase
{
    use RefreshDatabase;

    private function makeUser(array $overrides = []): User
    {
        return User::create(array_merge([
            'name' => 'Dr. Sample Researcher',
            'email' => 'researcher@brin.go.id',
            'password' => Hash::make('user12345'),
            'role' => 'user',
            'is_active' => true,
        ], $overrides));
    }

    private function loginMessage(string $email, string $password): string
    {
        return (string) $this->postJson('/api/login', compact('email', 'password'))
            ->assertStatus(422)->json('errors.email.0');
    }

    public function test_a_wrong_password_does_not_reveal_that_an_account_is_deactivated(): void
    {
        $this->makeUser(['is_active' => false]);

        $unknown = $this->loginMessage('nobody@brin.go.id', 'wrong');
        $deactivated = $this->loginMessage('researcher@brin.go.id', 'wrong');

        $this->assertSame($unknown, $deactivated);
    }

    /** Otherwise an unknown address answers measurably faster than a real one. */
    public function test_an_unknown_email_still_costs_one_password_check(): void
    {
        Hash::partialMock()->shouldReceive('check')->once()->andReturnFalse();

        $this->loginMessage('nobody@brin.go.id', 'wrong');
    }

    public static function publicWriteRoutes(): array
    {
        return [
            'login' => ['/api/login'],
            'register' => ['/api/access-requests'],
            'forgot password' => ['/api/password-reset-requests'],
            'public support' => ['/api/messages/public'],
        ];
    }

    /**
     * One IPv6 subscriber holds a whole /64, so counting single addresses
     * would hand out a fresh allowance for every address in it.
     */
    #[DataProvider('publicWriteRoutes')]
    public function test_rotating_ipv6_addresses_share_one_allowance(string $path): void
    {
        for ($i = 1; $i <= 5; $i++) {
            $this->withServerVariables(['REMOTE_ADDR' => "2001:db8:1:2::{$i}"])
                ->postJson($path)->assertUnprocessable();
        }

        $this->withServerVariables(['REMOTE_ADDR' => '2001:db8:1:2:aaaa:bbbb:cccc:dddd'])
            ->postJson($path)->assertTooManyRequests();

        // A different subscriber is unaffected.
        $this->withServerVariables(['REMOTE_ADDR' => '2001:db8:1:3::1'])
            ->postJson($path)->assertUnprocessable();
    }

    #[DataProvider('publicWriteRoutes')]
    public function test_ipv4_addresses_are_still_counted_separately(string $path): void
    {
        for ($i = 0; $i < 5; $i++) {
            $this->withServerVariables(['REMOTE_ADDR' => '198.51.100.7'])
                ->postJson($path)->assertUnprocessable();
        }

        $this->withServerVariables(['REMOTE_ADDR' => '198.51.100.7'])
            ->postJson($path)->assertTooManyRequests();
        $this->withServerVariables(['REMOTE_ADDR' => '198.51.100.8'])
            ->postJson($path)->assertUnprocessable();
    }

    /** A stolen token must not become unlimited guesses at the password. */
    public function test_guessing_the_current_password_is_rate_limited(): void
    {
        $this->actingAs($this->makeUser(), 'sanctum');
        $payload = ['current_password' => 'wrong', 'password' => 'NewPassword1', 'password_confirmation' => 'NewPassword1'];

        for ($i = 0; $i < 5; $i++) {
            $this->postJson('/api/me/password', $payload)->assertUnprocessable();
        }

        $this->postJson('/api/me/password', $payload)->assertTooManyRequests();
    }
}
