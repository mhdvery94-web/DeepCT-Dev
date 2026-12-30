<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * What a model does with an upload.
 *
 * Every model registered before this interpolates CT frames, so that is the
 * default and existing rows need no backfill. The run keeps its own copy:
 * results must stay readable after the model is edited or deleted.
 */
return new class extends Migration
{
    public function up(): void
    {
        foreach (['models' => 'version', 'analysis_records' => 'model_id'] as $table => $after) {
            Schema::table($table, function (Blueprint $blueprint) use ($after) {
                $blueprint->string('task', 40)->default('frame_interpolation')->after($after);
            });
        }
    }

    public function down(): void
    {
        foreach (['models', 'analysis_records'] as $table) {
            Schema::table($table, fn (Blueprint $blueprint) => $blueprint->dropColumn('task'));
        }
    }
};
