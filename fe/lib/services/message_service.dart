import '../config/api_config.dart';
import '../models/chat_message.dart';
import '../models/pagination.dart';
import 'api_client.dart';

/// IT support, as messaging.
///
/// The researcher's calls take no conversation id — they have exactly one
/// thread, so "mine" is the only thing they could mean. The admin calls do,
/// because an inbox is a list of other people's.
class MessageService {
  final ApiClient _api = ApiClient.instance;

  // ------------------------------------------------------------ researcher

  /// GET /messages — my thread, with everything said in it.
  Future<Conversation> myThread() async {
    final body = await _api.get(ApiConfig.messages);

    return Conversation.fromJson(Map<String, dynamic>.from(body['data'] as Map));
  }

  /// POST /messages — say something. Creates the thread on first use.
  Future<ChatMessage> send(String body) async {
    final response = await _api.post(ApiConfig.messages, data: {'body': body});

    return ChatMessage.fromJson(
      Map<String, dynamic>.from(response['data'] as Map),
    );
  }

  /// POST /messages/read — I have seen the replies.
  Future<void> markRead() async {
    await _api.post('${ApiConfig.messages}/read');
  }

  // ---------------------------------------------------------------- public

  /// POST /messages/public — from the sign-in page, no token needed.
  ///
  /// For people who cannot sign in, which is the usual reason to press "IT
  /// Support" there. The answer arrives by email, not in the app, because
  /// there is no account session to show it in.
  Future<String> sendPublic({
    required String name,
    required String email,
    required String body,
  }) async {
    final response = await _api.post(
      '${ApiConfig.messages}/public',
      data: {'name': name, 'email': email, 'body': body},
    );

    return response['message']?.toString() ??
        'Message sent. An administrator will reply by email.';
  }

  // ----------------------------------------------------------------- admin

  /// GET /admin/conversations — the inbox.
  Future<({PaginatedResult<Conversation> page, int unreadConversations})> inbox({
    int page = 1,
    bool archived = false,
    bool unreadOnly = false,
    String? search,
  }) async {
    final body = await _api.get(
      ApiConfig.adminConversations,
      query: {
        'page': page,
        if (archived) 'archived': 1,
        if (unreadOnly) 'unread': 1,
        'search': search,
      },
    );

    final items = (body['data'] as List? ?? [])
        .map((e) => Conversation.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    final meta = body['meta'];

    return (
      page: PaginatedResult(
        items: items,
        pagination: body['pagination'] != null
            ? Pagination.fromJson(
                Map<String, dynamic>.from(body['pagination'] as Map),
              )
            : const Pagination.empty(),
      ),
      unreadConversations: meta is Map
          ? (meta['unread_conversations'] as num?)?.toInt() ?? 0
          : 0,
    );
  }

  /// GET /admin/conversations/{id}
  Future<Conversation> thread(int id) async {
    final body = await _api.get('${ApiConfig.adminConversations}/$id');

    return Conversation.fromJson(Map<String, dynamic>.from(body['data'] as Map));
  }

  /// POST /admin/conversations/{id}/reply
  Future<ChatMessage> reply(int id, String body) async {
    final response = await _api.post(
      '${ApiConfig.adminConversations}/$id/reply',
      data: {'body': body},
    );

    return ChatMessage.fromJson(
      Map<String, dynamic>.from(response['data'] as Map),
    );
  }

  /// POST /admin/conversations/{id}/read
  Future<void> markThreadRead(int id) async {
    await _api.post('${ApiConfig.adminConversations}/$id/read');
  }

  /// PATCH /admin/conversations/{id} — archive or restore.
  Future<Conversation> setArchived(int id, bool archived) async {
    final body = await _api.patch(
      '${ApiConfig.adminConversations}/$id',
      data: {'is_archived': archived},
    );

    return Conversation.fromJson(Map<String, dynamic>.from(body['data'] as Map));
  }

  /// DELETE /admin/conversations/{id}
  Future<void> delete(int id) async {
    await _api.delete('${ApiConfig.adminConversations}/$id');
  }

  // ----------------------------------------- unified cross-account messaging

  /// GET /chat/accounts — active accounts available for direct messaging.
  Future<List<ChatAccount>> chatAccounts({String? search}) async {
    final body = await _api.get(
      ApiConfig.chatAccounts,
      query: {if (search != null && search.trim().isNotEmpty) 'search': search.trim()},
    );
    return (body['data'] as List? ?? [])
        .whereType<Map>()
        .map((e) => ChatAccount.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// GET /chat/threads — unified inbox (direct + support) for any role.
  Future<({List<UnifiedChatThread> threads, int unreadTotal})> chatThreads({
    String type = 'all',
    bool archived = false,
    String? search,
  }) async {
    final body = await _api.get(
      ApiConfig.chatThreads,
      query: {
        if (type != 'all') 'type': type,
        if (archived) 'archived': 1,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    final items = (body['data'] as List? ?? [])
        .whereType<Map>()
        .map((e) => UnifiedChatThread.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final meta = body['meta'];
    final unread = meta is Map ? (meta['unread_total'] as num?)?.toInt() ?? 0 : 0;
    return (threads: items, unreadTotal: unread);
  }

  /// POST /chat/threads — start or open a direct or support thread.
  Future<UnifiedChatThread> startChatThread({
    int? recipientId,
    String? type,
  }) async {
    final body = await _api.post(
      ApiConfig.chatThreads,
      data: {
        'recipient_id': ?recipientId,
        'type': ?type,
      },
    );
    return UnifiedChatThread.fromJson(
      Map<String, dynamic>.from(body['data'] as Map),
    );
  }

  /// GET /chat/threads/{id} — load one thread with all unified messages.
  Future<UnifiedChatThread> showChatThread(int id) async {
    final body = await _api.get('${ApiConfig.chatThreads}/$id');
    return UnifiedChatThread.fromJson(
      Map<String, dynamic>.from(body['data'] as Map),
    );
  }

  /// POST /chat/threads/{id}/messages — send message in direct/support thread.
  Future<UnifiedChatMessage> sendChatMessage(int threadId, String text) async {
    final body = await _api.post(
      '${ApiConfig.chatThreads}/$threadId/messages',
      data: {'body': text},
    );
    return UnifiedChatMessage.fromJson(
      Map<String, dynamic>.from(body['data'] as Map),
    );
  }

  /// POST /chat/threads/{id}/read — mark other side's messages as read.
  Future<void> markChatThreadRead(int threadId) async {
    await _api.post('${ApiConfig.chatThreads}/$threadId/read');
  }

  /// DELETE /chat/threads/{id} — delete an accessible conversation thread.
  Future<void> deleteChatThread(int threadId) async {
    await _api.delete('${ApiConfig.chatThreads}/$threadId');
  }

  /// DELETE /chat/threads/{id}/messages/{messageId} — delete a single message.
  Future<void> deleteChatMessage(int threadId, int messageId) async {
    await _api.delete('${ApiConfig.chatThreads}/$threadId/messages/$messageId');
  }
}

class ChatAccount {
  final int id;
  final String name;
  final String email;
  final String role;
  final String? institution;
  final String? avatarUrl;
  final String? avatarVersion;

  const ChatAccount({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    this.institution,
    this.avatarUrl,
    this.avatarVersion,
  });

  factory ChatAccount.fromJson(Map<String, dynamic> json) => ChatAccount(
    id: (json['id'] as num).toInt(),
    name: json['name']?.toString() ?? '',
    email: json['email']?.toString() ?? '',
    role: json['role']?.toString() ?? 'user',
    institution: json['institution']?.toString(),
    avatarUrl: json['avatar_url']?.toString(),
    avatarVersion: json['avatar_version']?.toString(),
  );
}

class UnifiedChatMessage {
  final int id;
  final int conversationId;
  final int? senderId;
  final String senderName;
  final String senderRole;
  final String? senderAvatarUrl;
  final String body;
  final bool isMine;
  final bool canDelete;
  final bool fromAdmin;
  final DateTime? readAt;
  final DateTime? createdAt;

  const UnifiedChatMessage({
    required this.id,
    required this.conversationId,
    this.senderId,
    required this.senderName,
    required this.senderRole,
    this.senderAvatarUrl,
    required this.body,
    required this.isMine,
    this.canDelete = false,
    required this.fromAdmin,
    this.readAt,
    this.createdAt,
  });

  factory UnifiedChatMessage.fromJson(Map<String, dynamic> json) =>
      UnifiedChatMessage(
        id: (json['id'] as num).toInt(),
        conversationId: (json['conversation_id'] as num?)?.toInt() ?? 0,
        senderId: (json['sender_id'] as num?)?.toInt(),
        senderName: json['sender_name']?.toString() ?? '',
        senderRole: json['sender_role']?.toString() ?? 'user',
        senderAvatarUrl: json['sender_avatar_url']?.toString(),
        body: json['body']?.toString() ?? '',
        isMine: json['is_mine'] == true,
        canDelete: json['can_delete'] == null
            ? (json['is_mine'] == true)
            : (json['can_delete'] == true),
        fromAdmin: json['from_admin'] == true,
        readAt: json['read_at'] != null
            ? DateTime.tryParse(json['read_at'].toString())
            : null,
        createdAt: json['created_at'] != null
            ? DateTime.tryParse(json['created_at'].toString())
            : null,
      );
}

class UnifiedChatThread {
  final int id;
  final String type; // 'direct' | 'support'
  final String title;
  final String subtitle;
  final bool isGuest;
  final String? guestEmail;
  final bool isArchived;
  final ChatAccount? counterpart;
  final String preview;
  final int unread;
  final DateTime? lastMessageAt;
  final bool canManage;
  final bool canDelete;
  final List<UnifiedChatMessage> messages;

  const UnifiedChatThread({
    required this.id,
    required this.type,
    required this.title,
    required this.subtitle,
    this.isGuest = false,
    this.guestEmail,
    this.isArchived = false,
    this.counterpart,
    this.preview = '',
    this.unread = 0,
    this.lastMessageAt,
    this.canManage = false,
    this.canDelete = true,
    this.messages = const [],
  });

  factory UnifiedChatThread.fromJson(Map<String, dynamic> json) =>
      UnifiedChatThread(
        id: (json['id'] as num).toInt(),
        type: json['type']?.toString() ?? 'support',
        title: json['title']?.toString() ?? '',
        subtitle: json['subtitle']?.toString() ?? '',
        isGuest: json['is_guest'] == true,
        guestEmail: json['guest_email']?.toString(),
        isArchived: json['is_archived'] == true,
        counterpart: json['counterpart'] is Map
            ? ChatAccount.fromJson(
                Map<String, dynamic>.from(json['counterpart'] as Map),
              )
            : null,
        preview: json['preview']?.toString() ?? '',
        unread: (json['unread'] as num?)?.toInt() ?? 0,
        lastMessageAt: json['last_message_at'] != null
            ? DateTime.tryParse(json['last_message_at'].toString())
            : null,
        canManage: json['can_manage'] == true,
        canDelete: json['can_delete'] == null ? true : json['can_delete'] == true,
        messages: (json['messages'] as List? ?? [])
            .whereType<Map>()
            .map(
              (e) => UnifiedChatMessage.fromJson(Map<String, dynamic>.from(e)),
            )
            .toList(),
      );
}
