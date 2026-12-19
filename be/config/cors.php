<?php

return [
    'paths' => ['api/*', 'sanctum/csrf-cookie'],
    'allowed_methods' => ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    'allowed_origins' => [
        'https://www.deepct-ai.com',
        'https://deepct-ai.com',
        'http://localhost:3000',
        'http://127.0.0.1:3000',
        'http://localhost:8080',
        'http://127.0.0.1:8080',
        'http://100.85.94.74:8088',
        'http://100.85.5.67:3000',
        'http://192.168.1.146:8088',
    ],
    'allowed_origins_patterns' => [],
    'allowed_headers' => ['Content-Type', 'Authorization', 'Accept', 'X-Requested-With', 'X-XSRF-TOKEN', 'ngrok-skip-browser-warning'],
    'exposed_headers' => ['X-Checksum-MD5', 'Content-MD5', 'Content-Disposition', 'Content-Length', 'Content-Range', 'Accept-Ranges'],
    'max_age' => 600,
    'supports_credentials' => false,
];
