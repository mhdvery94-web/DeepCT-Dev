<?php

namespace Tests\Feature;

use App\Services\WorkerRequest;
use Tests\TestCase;

/**
 * Losing one reply must cost one frame, not the whole job.
 *
 * A prediction that gives up is queued again from its first frame, so a lost
 * reply moves to the next network path instead. These run against real sockets,
 * because a faked failure cannot tell a refusal from a reply that never came.
 */
class WorkerFailoverTest extends TestCase
{
    /** @var list<resource> */
    private array $servers = [];

    protected function tearDown(): void
    {
        foreach ($this->servers as $server) {
            proc_terminate($server);
            proc_close($server);
        }

        parent::tearDown();
    }

    public function test_a_refused_connection_moves_to_the_next_path(): void
    {
        $this->assertSecondPathAnswers($this->unusedAddress());
    }

    public function test_a_worker_that_never_answers_costs_one_frame_not_the_job(): void
    {
        $this->assertSecondPathAnswers($this->startServer('sleep(20);'));
    }

    public function test_a_worker_that_hangs_up_costs_one_frame_not_the_job(): void
    {
        $this->assertSecondPathAnswers($this->startServer('fread($c, 65536); fclose($c);'));
    }

    private function assertSecondPathAnswers(string $first): void
    {
        $second = $this->startServer(
            'fread($c, 65536); fwrite($c, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"); fclose($c);'
        );

        [$response, $attempted] = $this->sendThrough([$first, $second]);

        $this->assertSame('ok', $response->body());
        $this->assertSame(["http://{$first}/predict", "http://{$second}/predict"], $attempted);
    }

    /** @param  list<string>  $addresses */
    private function sendThrough(array $addresses): array
    {
        $attempted = [];
        config()->set('services.ai_model_server.base_url', "http://{$addresses[0]}");
        config()->set('services.ai_model_server.fallback_base_urls', ["http://{$addresses[1]}"]);

        $worker = app(WorkerRequest::class);
        $response = $worker->sendWithFallback(
            "http://{$addresses[0]}/predict",
            function (string $url) use ($worker, &$attempted) {
                $attempted[] = $url;

                return $worker->for(null, 1)->post($url, ['time_scalar' => '0.5']);
            }
        );

        return [$response, $attempted];
    }

    private function startServer(string $onConnection): string
    {
        $script = '$s = stream_socket_server("tcp://127.0.0.1:0"); echo stream_socket_get_name($s, false), "\n";'
            . 'while ($c = @stream_socket_accept($s, 20)) { ' . $onConnection . ' }';
        $server = proc_open([PHP_BINARY, '-n', '-r', $script], [1 => ['pipe', 'w']], $pipes);
        $this->servers[] = $server;

        return trim(fgets($pipes[1]));
    }

    private function unusedAddress(): string
    {
        $socket = stream_socket_server('tcp://127.0.0.1:0');
        $address = stream_socket_get_name($socket, false);
        fclose($socket);

        return $address;
    }
}
