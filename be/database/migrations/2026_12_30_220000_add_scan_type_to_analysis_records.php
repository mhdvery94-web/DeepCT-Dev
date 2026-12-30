<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * How far the object was turned while a sinogram was recorded.
 *
 * The model server guesses this when it is not told, and the guess misses most
 * 180° scans, so the researcher can say it when starting the run.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('analysis_records', fn (Blueprint $table) => $table->string('scan_type', 10)->default('auto')->after('task'));
    }

    public function down(): void
    {
        Schema::table('analysis_records', fn (Blueprint $table) => $table->dropColumn('scan_type'));
    }
};
