<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('users', function (Blueprint $table) {
            if (!Schema::hasColumn('users', 'first_name')) {
                $table->string('first_name', 100)->nullable()->after('id');
            }
            if (!Schema::hasColumn('users', 'last_name')) {
                $table->string('last_name', 100)->nullable()->after('first_name');
            }
            if (!Schema::hasColumn('users', 'institution')) {
                $table->string('institution', 255)->nullable()->after('phone');
            }
        });

        // Backfill existing users from their access_requests (if any) or full name.
        $users = DB::table('users')->get();
        foreach ($users as $user) {
            $requestRow = DB::table('access_requests')
                ->where('created_user_id', $user->id)
                ->orWhere('email', $user->email)
                ->orderByDesc('id')
                ->first();

            $firstName = $user->first_name;
            $lastName = $user->last_name;
            $institution = $user->institution;
            $phone = $user->phone;

            if ($requestRow) {
                $firstName ??= $requestRow->first_name;
                $lastName ??= $requestRow->last_name;
                $institution ??= $requestRow->institution;
                $phone ??= $requestRow->phone;
            }

            if ($firstName === null || $lastName === null) {
                $parts = preg_split('/\s+/', trim((string) $user->name), 2);
                $firstName ??= $parts[0] ?? '';
                $lastName ??= $parts[1] ?? '';
            }

            if ($institution === null && str_ends_with(strtolower((string) $user->email), '@brin.go.id')) {
                $institution = 'BRIN';
            }

            DB::table('users')->where('id', $user->id)->update([
                'first_name' => $firstName,
                'last_name' => $lastName,
                'institution' => $institution,
                'phone' => $phone,
            ]);
        }
    }

    public function down(): void
    {
        Schema::table('users', function (Blueprint $table) {
            $drops = array_values(array_filter(
                ['first_name', 'last_name', 'institution'],
                static fn (string $col) => Schema::hasColumn('users', $col),
            ));
            if ($drops !== []) {
                $table->dropColumn($drops);
            }
        });
    }
};
