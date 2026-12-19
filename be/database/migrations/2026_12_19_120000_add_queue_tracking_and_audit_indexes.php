<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('analysis_records', function (Blueprint $table) {
            if (!Schema::hasColumn('analysis_records', 'queued_at')) {
                $table->timestamp('queued_at')->nullable()->after('status');
            }
            if (!Schema::hasColumn('analysis_records', 'processing_started_at')) {
                $table->timestamp('processing_started_at')->nullable()->after('queued_at');
            }
            if (!Schema::hasColumn('analysis_records', 'expected_output_files_count')) {
                $table->unsignedInteger('expected_output_files_count')->nullable()->after('input_files_count');
            }

            $table->index(['status', 'created_at', 'id'], 'ar_status_created_id_idx');
            $table->index(['user_id', 'created_at'], 'ar_user_created_idx');
            $table->index(['status', 'updated_at'], 'ar_status_updated_idx');
        });

        Schema::table('user_activities', function (Blueprint $table) {
            $table->index('created_at', 'ua_created_at_idx');
            $table->index(['user_id', 'created_at'], 'ua_user_created_idx');
            $table->index('activity_type', 'ua_activity_type_idx');
        });

        Schema::table('messages', function (Blueprint $table) {
            $table->index(['conversation_id', 'read_at', 'user_id'], 'msg_conv_read_user_idx');
            $table->index(['conversation_id', 'read_at', 'from_admin'], 'msg_conv_read_admin_idx');
        });
    }

    public function down(): void
    {
        Schema::table('messages', function (Blueprint $table) {
            $table->dropIndex('msg_conv_read_user_idx');
            $table->dropIndex('msg_conv_read_admin_idx');
        });

        Schema::table('user_activities', function (Blueprint $table) {
            $table->dropIndex('ua_created_at_idx');
            $table->dropIndex('ua_user_created_idx');
            $table->dropIndex('ua_activity_type_idx');
        });

        Schema::table('analysis_records', function (Blueprint $table) {
            $table->dropIndex('ar_status_created_id_idx');
            $table->dropIndex('ar_user_created_idx');
            $table->dropIndex('ar_status_updated_idx');

            $cols = array_values(array_filter(
                ['queued_at', 'processing_started_at', 'expected_output_files_count'],
                fn (string $col) => Schema::hasColumn('analysis_records', $col)
            ));
            if ($cols !== []) {
                $table->dropColumn($cols);
            }
        });
    }
};
