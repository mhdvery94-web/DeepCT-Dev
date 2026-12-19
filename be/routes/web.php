<?php

use App\Http\Controllers\HealthController;
use App\Http\Controllers\VersionController;
use Illuminate\Support\Facades\Route;

// Serve lightweight API health status instead of default Laravel welcome page.
Route::get('/', HealthController::class);

Route::get('/api/health', HealthController::class);
Route::get('/api/version', VersionController::class);
