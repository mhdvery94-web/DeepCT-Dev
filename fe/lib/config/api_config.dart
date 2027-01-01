class ApiConfig {
  /// Backend base URL, including the `/api` prefix.
  ///
  /// Defaults to the production HTTPS API (`https://api.deepct-ai.com/api`)
  /// behind Cloudflare Tunnel on Raspberry Pi 5.
  ///
  /// Every other target is supplied at build time:
  ///
  /// ```
  /// # Production Android release (default)
  /// flutter build apk --release --target-platform android-arm64 --dart-define=API_BASE_URL=https://api.deepct-ai.com/api
  ///
  /// # Android emulator talking to the host machine
  /// flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000/api
  ///
  /// # Web against a local backend (the backend must allow the origin)
  /// flutter run -d chrome --dart-define=API_BASE_URL=http://127.0.0.1:8000/api
  /// ```
  ///
  /// A release build refuses cleartext HTTP everywhere. LAN, VPN and localhost
  /// origins are permitted by the debug source set only.
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://api.deepct-ai.com/api',
  );

  // Timeouts
  static const int connectTimeout = 12000; // 12 seconds (snappy fail if VPN off)
  static const int receiveTimeout = 30000; // 30 seconds

  // API Endpoints
  static const String login = '/login';
  static const String logout = '/logout';
  static const String user = '/user';

  // Public: request an account from the landing page
  static const String accessRequests = '/access-requests';

  // IT support & unified cross-account messaging.
  static const String messages = '/messages';
  static const String chatAccounts = '/chat/accounts';
  static const String chatThreads = '/chat/threads';

  // The bell
  static const String notifications = '/notifications';

  // Public: the Android app currently offered on the website
  static const String mobileAppLatest = '/mobile-app/latest';

  // Public: research news for the landing-page slideshow
  static const String news = '/news';

  // Admin endpoints
  static const String adminUsers = '/admin/users';
  static const String adminAccessRequests = '/admin/access-requests';
  static const String adminConversations = '/admin/conversations';
  static const String adminNews = '/admin/news';

  static const String adminModels = '/admin/models';
  static const String adminModelUploads = '/admin/model-uploads';
  static const String adminActivities = '/admin/activities';
  static const String adminQueue = '/admin/queue';
  static const String adminStorage = '/admin/storage';
  static const String adminStorageCleanup = '/admin/storage/cleanup';

  // Self-service endpoints (any signed-in user, not admin-only)
  static const String meAvatar = '/me/avatar';
  static const String meActivities = '/me/activities';
  static const String meStats = '/me/stats';
  static const String meModels = '/me/models';
  static const String meModelsRefresh = '/me/models/refresh';
  static const String mePassword = '/me/password';

  // Prediction pipeline (FASE 3)
  static const String predictions = '/predictions';
  static const String predictionUploads = '/predictions/uploads';
}
