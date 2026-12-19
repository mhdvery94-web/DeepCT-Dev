<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Extend conversations to support peer-to-peer direct messaging between any
 * active accounts while preserving existing 1-per-user support & guest threads.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('conversations', function (Blueprint $table) {
            $table->string('type', 20)->default('support')->after('id');
            $table->foreignId('recipient_id')->nullable()->after('user_id')
                ->constrained('users')->cascadeOnDelete();
            $table->string('direct_pair_key', 64)->nullable()->unique()->after('recipient_id');
        });

        // Create a non-unique index on user_id first so MariaDB/MySQL retains
        // an index backing conversations_user_id_foreign before dropping unique.
        Schema::table('conversations', function (Blueprint $table) {
            $table->index('user_id', 'conversations_user_id_index');
        });

        Schema::table('conversations', function (Blueprint $table) {
            $table->dropUnique('conversations_user_id_unique');
        });

        Schema::table('conversations', function (Blueprint $table) {
            $table->index(['type', 'last_message_at'], 'conversations_type_last_msg_idx');
            $table->index(['recipient_id', 'last_message_at'], 'conversations_recipient_last_msg_idx');
        });
    }

    public function down(): void
    {
        Schema::table('conversations', function (Blueprint $table) {
            $table->dropIndex('conversations_type_last_msg_idx');
            $table->dropIndex('conversations_recipient_last_msg_idx');
            $table->dropUnique(['direct_pair_key']);
            $table->dropConstrainedForeignId('recipient_id');
            $table->dropColumn(['type', 'direct_pair_key']);
            $table->unique('user_id', 'conversations_user_id_unique');
            $table->dropIndex('conversations_user_id_index');
        });
    }
};
