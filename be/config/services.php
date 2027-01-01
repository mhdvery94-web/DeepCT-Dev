<?php

return [

    /*
    |--------------------------------------------------------------------------
    | Third Party Services
    |--------------------------------------------------------------------------
    |
    | This file is for storing the credentials for third party services such
    | as Mailgun, Postmark, AWS and more. This file provides the de facto
    | location for this type of information, allowing packages to have
    | a conventional file to locate the various service credentials.
    |
    */

    'postmark' => [
        'key' => env('POSTMARK_API_KEY'),
    ],

    'resend' => [
        'key' => env('RESEND_API_KEY'),
    ],

    'ses' => [
        'key' => env('AWS_ACCESS_KEY_ID'),
        'secret' => env('AWS_SECRET_ACCESS_KEY'),
        'region' => env('AWS_DEFAULT_REGION', 'us-east-1'),
    ],

    'slack' => [
        'notifications' => [
            'bot_user_oauth_token' => env('SLACK_BOT_USER_OAUTH_TOKEN'),
            'channel' => env('SLACK_BOT_USER_DEFAULT_CHANNEL'),
        ],
    ],

    'ai_model_server' => [
        'base_url' => env('AI_MODEL_SERVER_BASE_URL'),
        'credentials' => env('AI_WORKER_CREDENTIALS') === null ? null
            : json_decode(env('AI_WORKER_CREDENTIALS'), true, flags: JSON_THROW_ON_ERROR),
        'fallback_base_urls' => array_values(array_filter(array_map(
            'trim',
            explode(',', (string) env('AI_MODEL_SERVER_FALLBACK_BASE_URLS', ''))
        ))),
    ],
];
