<?php

namespace App\Events;

use App\Models\Model;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

class ModelStatusChanged implements ShouldBroadcastNow
{
    public readonly array $payload;

    public function __construct(Model $model)
    {
        $this->payload = [
            'id' => $model->id,
            'name' => $model->name,
            'version' => $model->version,
            'status' => $model->status,
            'is_active' => (bool) $model->is_active,
            'is_available' => (bool) $model->is_active && in_array($model->status, ['online', 'trouble'], true),
            'last_health_check' => $model->last_health_check?->toIso8601String(),
            'health_check_reason' => $model->status === 'online' ? null : $model->health_check_reason,
            'ts' => now()->toIso8601String(),
        ];
    }

    public function broadcastOn(): array
    {
        return [new PrivateChannel('models')];
    }

    public function broadcastAs(): string
    {
        return 'model.status.changed';
    }

    public function broadcastWith(): array
    {
        return $this->payload;
    }
}
