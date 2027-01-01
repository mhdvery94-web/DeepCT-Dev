<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class ValidateApiQuery
{
    public function handle(Request $request, Closure $next): Response
    {
        if ($request->isMethod('GET') && $request->query()) {
            $request->validate([
                'page' => 'sometimes|integer|min:1',
                'per_page' => 'sometimes|integer|between:1,100',
                'limit' => 'sometimes|integer|min:1',
                'after_id' => 'sometimes|integer|min:0',
                'user_id' => 'sometimes|nullable|integer|min:1',
                'search' => 'sometimes|nullable|string|max:500',
                'type' => 'sometimes|nullable|string|max:100',
                'status' => 'sometimes|nullable|string|max:100',
                'role' => 'sometimes|nullable|string|max:100',
                'date_from' => 'sometimes|nullable|date',
                'date_to' => 'sometimes|nullable|date',
                'size' => 'sometimes|integer|min:1',
                'archived' => 'sometimes|nullable|in:0,1,true,false,yes,no,on,off,all',
                'unread' => 'sometimes|nullable|in:0,1,true,false,yes,no,on,off',
            ]);
        }

        return $next($request);
    }
}
