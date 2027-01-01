<?php

return [
    'paths' => ['api/*', 'sanctum/csrf-cookie'],
    'allowed_methods' => ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    'allowed_origins' => env('APP_ENV') === 'local'
        ? ['https://deepct-ai.com', 'https://www.deepct-ai.com', 'http://localhost:3000', 'http://127.0.0.1:3000', 'http://localhost:8080', 'http://127.0.0.1:8080']
        : ['https://deepct-ai.com', 'https://www.deepct-ai.com'],
    'allowed_origins_patterns' => [],
    'allowed_headers' => ['Content-Type', 'Authorization', 'Accept', 'X-Requested-With', 'X-XSRF-TOKEN', 'Content-Range', 'Range', 'Upload-Offset'],
    'exposed_headers' => ['X-Checksum-MD5', 'Content-MD5', 'Content-Disposition', 'Content-Length', 'Content-Range', 'Accept-Ranges', 'Retry-After'],
    'max_age' => 600,
    'supports_credentials' => false,
];
