export type UserRole = "admin" | "user";

export type DeepCtUser = {
  id: number;
  first_name?: string | null;
  last_name?: string | null;
  name: string;
  email: string;
  phone?: string | null;
  institution?: string | null;
  role: UserRole;
  is_active: boolean;
  avatar_url?: string | null;
  avatar_version?: string | null;
  must_change_password: boolean;
  last_login_at?: string | null;
  created_at?: string | null;
};

export type NewsPost = {
  id: number;
  title: string;
  summary: string;
  body?: string | null;
  has_image: boolean;
  image_url?: string | null;
  has_video: boolean;
  video_url?: string | null;
  media_version?: string | null;
  video_size_bytes?: number | null;
  published_at?: string | null;
  sort_order?: number;
};

export type UserStats = {
  activities_total: number;
  activities_today: number;
  analyses_total: number;
  analyses_by_status: Record<string, number>;
  models_online: number;
  models_trouble?: number;
  models_offline?: number;
  models_total: number;
  users_total?: number;
  users_active?: number;
  users_inactive?: number;
  pending_requests?: number;
  free_bytes?: number | null;
};

export function avatarBackendUrl(userId: number | string, version?: string | null): string {
  return version
    ? `/api/backend/users/${userId}/avatar?v=${encodeURIComponent(version)}`
    : `/api/backend/users/${userId}/avatar`;
}

export type ApiEnvelope<T> = {
  success: boolean;
  message?: string;
  data: T;
  errors?: Record<string, string[]>;
};
