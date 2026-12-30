<?php

namespace App\Services;

use Exception;

/** The model read this sinogram and declined it. The code is stable; the message is for people. */
class SinogramRejectedException extends Exception
{
    public function __construct(public readonly string $reasonCode, string $message)
    {
        parent::__construct($message);
    }
}
