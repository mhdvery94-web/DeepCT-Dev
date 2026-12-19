class ApiConfig {
  /// Backend base URL, including the `/api` prefix.
  ///
  /// Defaults directly to the Raspberry Pi 5 self-hosted gateway over the
  /// private NetBird mesh (`http://100.85.94.74:8088/api`) — NO Vercel and
  /// NO Ngrok tunnel required.
  ///
  /// Every other target is supplied at build time:
  ///
  /// ```
  /// # Android device over NetBird mesh (default)
  /// flutter build apk --dart-define=API_BASE_URL=http://100.85.94.74:8088/api
  ///
  /// # Android emulator talking to the host machine
  /// flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000/api
  ///
  /// # Web against a local backend (the backend must allow the origin)
  /// flutter run -d chrome --dart-define=API_BASE_URL=http://127.0.0.1:8000/api
  /// ```
  ///
  /// Plain-HTTP overrides only work on Android, where the manifest sets
  /// `android:usesCleartextTraffic="true"`.
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://100.85.94.74:8088/api',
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
