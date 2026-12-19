<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use App\Models\AccessRequest;
use App\Models\AnalysisRecord;
use App\Models\Model;
use App\Models\User;
use App\Models\UserActivity;
use App\Services\StorageGuard;

class AdminStatsController extends Controller
{
    public function show(StorageGuard $storage)
    {
        $modelsByStatus = Model::query()
            ->selectRaw('status, COUNT(*) as count')
            ->groupBy('status')
            ->pluck('count', 'status');

        $usersActive = User::where('is_active', true)->count();
        $usersTotal = User::count();

        $recentActivities = UserActivity::with('user:id,name,email,avatar_path')
            ->orderByDesc('created_at')
            ->limit(10)
            ->get();

        return response()->json(['success' => true, 'data' => [
            'activities_total' => UserActivity::count(),
            'activities_today' => UserActivity::whereDate('created_at', today())->count(),
            'analyses_total' => AnalysisRecord::count(),
            'analyses_by_status' => AnalysisRecord::selectRaw('status, COUNT(*) as count')->groupBy('status')->pluck('count', 'status')->map(fn ($count) => (int) $count),
            'models_online' => Model::query()->where('is_active', true)->whereIn('status', ['online', 'trouble'])->count(),
            'models_healthy' => (int) $modelsByStatus->get('online', 0),
            'models_trouble' => (int) $modelsByStatus->get('trouble', 0),
            'models_offline' => (int) $modelsByStatus->get('offline', 0),
            'models_total' => Model::query()->count(),
            'users_total' => $usersTotal,
            'users_active' => $usersActive,
            'users_inactive' => max(0, $usersTotal - $usersActive),
            'pending_requests' => AccessRequest::where('status', 'pending')->count(),
            'free_bytes' => $storage->freeBytes(),
            'recent_activities' => $recentActivities,
        ]]);
    }
}
