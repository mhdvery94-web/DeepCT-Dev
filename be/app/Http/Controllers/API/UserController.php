<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use App\Models\User;
use App\Models\AnalysisRecord;
use App\Models\UserActivity;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Validator;
use Illuminate\Validation\Rule;

class UserController extends Controller
{
    /**
     * Default password for new users
     */
    const DEFAULT_PASSWORD = 'user12345678';

    /**
     * Display a listing of users with pagination
     */
    public function index(Request $request)
    {
        $perPage = max(1, min((int) $request->input('per_page', 15), 100));
        $search = $request->input('search');
        $role = $request->input('role');
        $status = $request->input('status');

        $query = User::query();

        // Name, email or phone. `username` used to lead this list; it was the
        // column an administrator was least likely to remember and the one
        // nobody chose for themselves.
        if ($search) {
            $query->where(function ($q) use ($search) {
                $q->where('name', 'like', "%{$search}%")
                  ->orWhere('first_name', 'like', "%{$search}%")
                  ->orWhere('last_name', 'like', "%{$search}%")
                  ->orWhere('email', 'like', "%{$search}%")
                  ->orWhere('phone', 'like', "%{$search}%")
                  ->orWhere('institution', 'like', "%{$search}%");
            });
        }

        // Filter by role
        if ($role) {
            $query->where('role', $role);
        }

        // Filter by status (ignore empty string ?status=)
        if ($status !== null && $status !== '') {
            $query->where('is_active', $status === 'active' ? 1 : 0);
        }

        $users = $query->orderBy('created_at', 'desc')->paginate($perPage);

        return response()->json([
            'success' => true,
            'data' => $users->items(),
            'pagination' => [
                'total' => $users->total(),
                'per_page' => $users->perPage(),
                'current_page' => $users->currentPage(),
                'last_page' => $users->lastPage(),
                'from' => $users->firstItem(),
                'to' => $users->lastItem(),
            ],
        ]);
    }

    /**
     * Store a newly created user
     */
    public function store(Request $request)
    {
        $validator = Validator::make($request->all(), [
            'first_name' => 'required_without:name|nullable|string|max:100',
            'last_name' => 'nullable|string|max:100',
            'name' => 'required_without:first_name|nullable|string|max:255',
            'phone' => 'nullable|string|max:30',
            'institution' => 'nullable|string|max:255',
            'email' => 'required|string|email|max:255|unique:users',
            'role' => ['required', Rule::in(['admin', 'user'])],
            'password' => 'nullable|string|min:8',
        ]);

        if ($validator->fails()) {
            return response()->json([
                'success' => false,
                'errors' => $validator->errors(),
            ], 422);
        }

        [$firstName, $lastName, $fullName] = $this->resolveNameParts(
            $request->input('first_name'),
            $request->input('last_name'),
            $request->input('name'),
        );

        // Use provided password or default
        $password = $request->input('password', self::DEFAULT_PASSWORD);
        $isDefault = $request->input('password') === null;

        $user = User::create([
            'first_name' => $firstName,
            'last_name' => $lastName,
            'name' => $fullName,
            'phone' => $request->input('phone'),
            'institution' => $request->input('institution'),
            'email' => $request->email,
            'role' => $request->role,
            'password' => Hash::make($password),
            // An account sitting on the published default is effectively
            // public. The platform is the only thing that can insist the
            // researcher picks their own, so it does.
            'must_change_password' => $isDefault,
            'is_active' => true,
        ]);

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'activity_type' => 'create_user',
            'description' => "Created new user: {$user->name}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'created_user_id' => $user->id,
                'role' => $user->role,
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'User created successfully',
            'data' => $user,
            'default_password' => $request->input('password') ? null : self::DEFAULT_PASSWORD,
        ], 201);
    }

    /**
     * Display the specified user
     */
    public function show($id)
    {
        $user = User::findOrFail($id);

        return response()->json([
            'success' => true,
            'data' => $user,
        ]);
    }

    /**
     * Update the specified user (first_name, last_name, name, phone, institution, email, role)
     */
    public function update(Request $request, $id)
    {
        $user = User::findOrFail($id);

        $validator = Validator::make($request->all(), [
            'first_name' => 'sometimes|nullable|string|max:100',
            'last_name' => 'sometimes|nullable|string|max:100',
            'name' => 'sometimes|required|string|max:255',
            'phone' => ['sometimes', 'nullable', 'string', 'max:30'],
            'institution' => ['sometimes', 'nullable', 'string', 'max:255'],
            'email' => ['sometimes', 'required', 'string', 'email', 'max:255', Rule::unique('users')->ignore($user->id)],
            'role' => ['sometimes', 'required', Rule::in(['admin', 'user'])],
        ]);

        if ($validator->fails()) {
            return response()->json([
                'success' => false,
                'errors' => $validator->errors(),
            ], 422);
        }

        $fields = ['first_name', 'last_name', 'name', 'phone', 'institution', 'email', 'role'];
        $oldData = $user->only($fields);
        $updates = $request->only($fields);

        if ($request->hasAny(['first_name', 'last_name', 'name'])) {
            [$firstName, $lastName, $fullName] = $this->resolveNameParts(
                $request->has('first_name') ? $request->input('first_name') : $user->first_name,
                $request->has('last_name') ? $request->input('last_name') : $user->last_name,
                $request->has('name') && !$request->hasAny(['first_name', 'last_name'])
                    ? $request->input('name')
                    : null,
            );
            $updates['first_name'] = $firstName;
            $updates['last_name'] = $lastName;
            $updates['name'] = $fullName;
        }

        $user->update($updates);

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'activity_type' => 'update_user',
            'description' => "Updated user: {$user->name}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'updated_user_id' => $user->id,
                'old_data' => $oldData,
                'new_data' => $user->only($fields),
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'User updated successfully',
            'data' => $user,
        ]);
    }

    /**
     * Keep `first_name`, `last_name`, and `name` synchronized whether a client
     * submits split fields or a legacy single `name`.
     *
     * @return array{0: string, 1: string, 2: string}
     */
    private function resolveNameParts(?string $firstName, ?string $lastName, ?string $fullName): array
    {
        $first = trim((string) $firstName);
        $last = trim((string) $lastName);

        if ($first !== '' || $last !== '') {
            $combined = trim($first . ' ' . $last);

            return [$first, $last, $combined];
        }

        $cleanFull = trim((string) $fullName);
        $parts = preg_split('/\s+/', $cleanFull, 2);

        return [$parts[0] ?? '', $parts[1] ?? '', $cleanFull];
    }

    /**
     * Remove the specified user from storage (permanent delete)
     */
    public function destroy(Request $request, $id)
    {
        $user = User::findOrFail($id);

        // Prevent deleting yourself
        if ($user->id === auth()->id()) {
            return response()->json([
                'success' => false,
                'message' => 'You cannot delete your own account',
            ], 403);
        }

        if (AnalysisRecord::where('user_id', $user->id)
            ->whereIn('status', ['pending', 'processing'])->exists()) {
            return response()->json([
                'success' => false,
                'message' => 'This account still has active work. Finish or cancel it before deleting the account.',
            ], 409);
        }

        $name = $user->name;
        $user->delete();

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'activity_type' => 'delete_user',
            'description' => "Deleted user: {$name}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'deleted_user_id' => $id,
                'name' => $name,
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'User deleted successfully',
        ]);
    }

    /**
     * Toggle user active status
     */
    public function toggleStatus(Request $request, $id)
    {
        $user = User::findOrFail($id);

        // Prevent disabling yourself
        if ($user->id === auth()->id()) {
            return response()->json([
                'success' => false,
                'message' => 'You cannot change your own status',
            ], 403);
        }

        $user->is_active = !$user->is_active;
        $user->save();

        // Disabling an account must also end sessions issued while it was
        // active, rather than leaving those tokens valid for seven days.
        if (!$user->is_active) {
            $user->tokens()->delete();
        }

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'activity_type' => 'toggle_user_status',
            'description' => "Changed user {$user->name} status to " . ($user->is_active ? 'active' : 'inactive'),
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'target_user_id' => $user->id,
                'new_status' => $user->is_active,
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'User status updated successfully',
            'data' => [
                'id' => $user->id,
                'is_active' => $user->is_active,
            ],
        ]);
    }

    /**
     * Reset user password to default
     */
    public function resetPassword(Request $request, $id)
    {
        $user = User::findOrFail($id);

        $user->password = Hash::make(self::DEFAULT_PASSWORD);
        // Back on the default, so the same rule applies again: the researcher
        // must choose a new one before reaching the console.
        $user->must_change_password = true;
        $user->save();

        // A password reset is often a response to lost credentials. Tokens
        // issued under the old password must not survive that reset.
        $user->tokens()->delete();

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'activity_type' => 'reset_password',
            'description' => "Reset password for user: {$user->name}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'target_user_id' => $user->id,
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'Password reset to default successfully',
            'default_password' => self::DEFAULT_PASSWORD,
        ]);
    }
}
