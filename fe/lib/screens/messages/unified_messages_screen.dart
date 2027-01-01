import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../services/api_client.dart';
import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../services/message_service.dart';
import '../../services/reverb_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/user_avatar.dart';

/// Unified cross-account messaging screen (identical format & features to Website).
/// Supports researcher <-> researcher, researcher <-> admin, admin <-> admin,
/// and legacy IT Support / guest threads.
class UnifiedMessagesScreen extends StatefulWidget {
  final bool isAdmin;
  final ValueChanged<int>? onUnreadChanged;

  const UnifiedMessagesScreen({
    super.key,
    this.isAdmin = false,
    this.onUnreadChanged,
  });

  @override
  State<UnifiedMessagesScreen> createState() => _UnifiedMessagesScreenState();
}

class _UnifiedMessagesScreenState extends State<UnifiedMessagesScreen>
    with WidgetsBindingObserver {
  final MessageService _service = MessageService();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _composerController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<UnifiedChatThread> _threads = [];
  UnifiedChatThread? _activeThread;
  int? _activeId;
  String _filterType = 'all';
  bool _showArchived = false;
  bool _loading = true;
  bool _sending = false;
  bool _threadsInFlight = false;
  bool _detailInFlight = false;
  bool _paused = false;
  int _detailSeq = 0;
  String? _error;
  Timer? _pollTimer;
  Timer? _searchDebounce;
  VoidCallback? _unsubUser;
  VoidCallback? _unsubChat;

  static final DateFormat _hm = DateFormat('HH:mm');
  static final DateFormat _dm = DateFormat('dd MMM');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ReverbClient.instance.stateNotifier.addListener(_onRealtimeChanged);
    _loadThreads();
    _restartPollTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _wireUserChannel());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ReverbClient.instance.stateNotifier.removeListener(_onRealtimeChanged);
    _unsubUser?.call();
    _unsubChat?.call();
    _pollTimer?.cancel();
    _searchDebounce?.cancel();
    _searchController.dispose();
    _composerController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _paused = true;
      _pollTimer?.cancel();
      _pollTimer = null;
    } else if (state == AppLifecycleState.resumed) {
      if (_paused) {
        _paused = false;
        _loadThreads(silent: true);
        if (_activeId != null) {
          _loadDetail(_activeId!, markRead: true, silent: true);
        }
        _restartPollTimer();
      }
    }
  }

  void _onRealtimeChanged() {
    if (!mounted || _paused) return;
    _restartPollTimer();
  }

  void _restartPollTimer() {
    _pollTimer?.cancel();
    if (_paused) return;
    final dur = ReverbClient.instance.isConnected
        ? const Duration(seconds: 60)
        : const Duration(seconds: 5);
    _pollTimer = Timer.periodic(dur, (_) {
      if (_paused) return;
      _loadThreads(silent: true);
      final id = _activeId;
      if (id != null) {
        _loadDetail(id, markRead: true, silent: true);
      }
    });
  }

  void _wireUserChannel() {
    if (!mounted) return;
    final auth = Provider.of<AuthProvider?>(context, listen: false);
    final uid = auth?.user?.id;
    if (uid == null) return;
    _unsubUser?.call();
    final off1 = ReverbClient.instance.subscribe(
      'private-user.$uid',
      'chat.message.sent',
      (payload) {
        if (_paused) return;
        _loadThreads(silent: true);
        final convId = (payload['conversation_id'] as num?)?.toInt();
        if (convId != null && convId == _activeId) {
          _loadDetail(convId, markRead: true, silent: true);
        }
      },
    );
    final off2 = ReverbClient.instance.subscribe(
      'private-user.$uid',
      'unread.updated',
      (_) {
        if (!_paused) _loadThreads(silent: true);
      },
    );
    _unsubUser = () {
      off1();
      off2();
    };
  }

  void _wireChatChannel(int? conversationId) {
    _unsubChat?.call();
    _unsubChat = null;
    if (conversationId == null) return;
    final channel = 'private-chat.$conversationId';
    final off1 = ReverbClient.instance.subscribe(channel, 'chat.message.sent', (_) {
      if (!_paused && _activeId == conversationId) {
        _loadDetail(conversationId, markRead: true, silent: true);
        _loadThreads(silent: true);
      }
    });
    final off2 = ReverbClient.instance.subscribe(channel, 'chat.message.deleted', (_) {
      if (!_paused && _activeId == conversationId) {
        _loadDetail(conversationId, markRead: false, silent: true);
        _loadThreads(silent: true);
      }
    });
    final off3 = ReverbClient.instance.subscribe(channel, 'chat.thread.read', (_) {
      if (!_paused && _activeId == conversationId) {
        _loadDetail(conversationId, markRead: false, silent: true);
      }
    });
    _unsubChat = () {
      off1();
      off2();
      off3();
    };
  }

  Future<void> _loadThreads({bool silent = false}) async {
    if (_threadsInFlight && silent) return;
    _threadsInFlight = true;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await _service.chatThreads(
        type: _filterType,
        archived: _showArchived,
        search: _searchController.text,
      );
      if (!mounted) return;
      setState(() {
        _threads = res.threads;
        _loading = false;
        _error = null;
      });
      widget.onUnreadChanged?.call(res.unreadTotal);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent) _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent) {
          _error = LocaleProvider.tr(
            context,
            id: 'Gagal memuat percakapan. ${readableError(e)}',
            en: 'Failed to load conversations. ${readableError(e)}',
            listen: false,
          );
        }
        _loading = false;
      });
    } finally {
      _threadsInFlight = false;
    }
  }

  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return (pos.maxScrollExtent - pos.pixels) < 140;
  }

  Future<void> _loadDetail(
    int id, {
    bool markRead = true,
    bool silent = false,
    bool forceScroll = false,
  }) async {
    if (_detailInFlight && silent) return;
    _detailInFlight = true;
    final seq = ++_detailSeq;
    final prevCount = (_activeThread?.id == id) ? _activeThread!.messages.length : -1;
    final wasNearBottom = _isNearBottom();
    if (!silent) {
      _activeId = id;
      _wireChatChannel(id);
    }
    try {
      final detail = await _service.showChatThread(id);
      if (!mounted || seq != _detailSeq || _activeId != id) return;
      setState(() {
        _activeId = id;
        _activeThread = detail;
      });
      final grew = prevCount >= 0 && detail.messages.length > prevCount;
      if (forceScroll || (grew && wasNearBottom) || prevCount == -1) {
        _scrollToBottom();
      }
      if (markRead && detail.unread > 0) {
        await _service.markChatThreadRead(id).catchError((_) {});
        if (mounted && _activeId == id) {
          _loadThreads(silent: true);
        }
      }
    } on ApiException catch (e) {
      if (!mounted || silent || seq != _detailSeq) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    } finally {
      _detailInFlight = false;
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _openAccountPicker() async {
    String t(String k) => LocaleProvider.of(context, k, listen: false);
    List<ChatAccount> accounts = [];
    String? loadErr;
    try {
      accounts = await _service.chatAccounts();
    } on ApiException catch (e) {
      loadErr = e.message;
    }
    if (!mounted) return;

    var query = '';
    final chosen = await showAppDialog<ChatAccount>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final filtered = accounts.where((a) {
            final q = query.trim().toLowerCase();
            if (q.isEmpty) return true;
            return a.name.toLowerCase().contains(q) ||
                a.email.toLowerCase().contains(q) ||
                (a.institution ?? '').toLowerCase().contains(q);
          }).toList();

          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('chat.pickAccount'),
                  style: Theme.of(ctx).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  decoration: InputDecoration(
                    hintText: t('chat.searchAccounts'),
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                  ),
                  onChanged: (v) => setLocal(() => query = v),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 320,
                  child: loadErr != null
                      ? Center(child: Text(loadErr))
                      : filtered.isEmpty
                          ? Center(child: Text(t('chat.noAccounts')))
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final acc = filtered[i];
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: UserAvatar(
                                    name: acc.name,
                                    avatarPath: acc.avatarUrl,
                                    avatarVersion: acc.avatarVersion,
                                    size: 36,
                                  ),
                                  title: Text(
                                    acc.name,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    '${acc.email}${acc.institution != null && acc.institution!.isNotEmpty ? ' · ${acc.institution}' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: _RoleChip(
                                    label: acc.role == 'admin'
                                        ? t('role.admin')
                                        : t('role.user'),
                                  ),
                                  onTap: () => Navigator.pop(ctx, acc),
                                );
                              },
                            ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(t('common.close')),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (chosen == null || !mounted) return;
    try {
      final thread = await _service.startChatThread(recipientId: chosen.id);
      if (!mounted) return;
      _detailSeq++;
      setState(() {
        _activeId = thread.id;
        _activeThread = thread;
      });
      _wireChatChannel(thread.id);
      await _loadThreads(silent: true);
      _scrollToBottom();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    }
  }

  Future<void> _openSupportThread() async {
    try {
      final thread = await _service.startChatThread(type: 'support');
      if (!mounted) return;
      _detailSeq++;
      setState(() {
        _activeId = thread.id;
        _activeThread = thread;
      });
      _wireChatChannel(thread.id);
      await _loadThreads(silent: true);
      _scrollToBottom();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    }
  }

  Future<void> _send() async {
    final text = _composerController.text.trim();
    final id = _activeId;
    if (text.isEmpty || id == null || _sending) return;

    setState(() => _sending = true);
    try {
      final msg = await _service.sendChatMessage(id, text);
      if (!mounted) return;
      _composerController.clear();
      setState(() {
        final cur = _activeThread;
        if (cur != null) {
          _activeThread = UnifiedChatThread(
            id: cur.id,
            type: cur.type,
            title: cur.title,
            subtitle: cur.subtitle,
            isGuest: cur.isGuest,
            guestEmail: cur.guestEmail,
            isArchived: false,
            counterpart: cur.counterpart,
            preview: msg.body,
            unread: 0,
            lastMessageAt: msg.createdAt,
            canManage: cur.canManage,
            canDelete: cur.canDelete,
            messages: [...cur.messages, msg],
          );
        }
      });
      _scrollToBottom();
      await _loadThreads(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleArchive(UnifiedChatThread thread) async {
    try {
      await _service.setArchived(thread.id, !thread.isArchived);
      if (!mounted) return;
      await _loadThreads(silent: true);
      if (_activeId == thread.id) {
        await _loadDetail(thread.id, markRead: false, silent: true);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    }
  }

  Future<void> _deleteThread(UnifiedChatThread thread) async {
    final ok = await showAppAlertDialog<bool>(
      context: context,
      title: LocaleProvider.of(context, 'common.delete', listen: false),
      content: Text(
        LocaleProvider.isIndonesian(context, listen: false)
            ? 'Hapus percakapan dengan "${thread.title}" secara permanen?'
            : 'Permanently delete the conversation with "${thread.title}"?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            LocaleProvider.of(context, 'common.cancel', listen: false),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimsonAccent),
          child: Text(
            LocaleProvider.of(context, 'common.delete', listen: false),
          ),
        ),
      ],
    );
    if (ok != true || !mounted) return;
    try {
      await _service.deleteChatThread(thread.id);
      if (!mounted) return;
      setState(() {
        if (_activeId == thread.id) {
          _activeId = null;
          _activeThread = null;
        }
        _threads = _threads.where((t) => t.id != thread.id).toList();
      });
      await _loadThreads(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    }
  }

  Future<void> _deleteMessage(
    UnifiedChatThread thread,
    UnifiedChatMessage msg,
  ) async {
    final ok = await showAppAlertDialog<bool>(
      context: context,
      title: LocaleProvider.tr(
        context,
        id: 'Hapus pesan',
        en: 'Delete message',
        listen: false,
      ),
      content: Text(
        LocaleProvider.tr(
          context,
          id: 'Hapus pesan ini dari percakapan?',
          en: 'Delete this message from the conversation?',
          listen: false,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            LocaleProvider.of(context, 'common.cancel', listen: false),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimsonAccent),
          child: Text(
            LocaleProvider.of(context, 'common.delete', listen: false),
          ),
        ),
      ],
    );
    if (ok != true || !mounted) return;
    try {
      await _service.deleteChatMessage(thread.id, msg.id);
      if (!mounted) return;
      setState(() {
        final cur = _activeThread;
        if (cur != null && cur.id == thread.id) {
          final remaining = cur.messages.where((m) => m.id != msg.id).toList();
          _activeThread = UnifiedChatThread(
            id: cur.id,
            type: cur.type,
            title: cur.title,
            subtitle: cur.subtitle,
            isGuest: cur.isGuest,
            guestEmail: cur.guestEmail,
            isArchived: cur.isArchived,
            counterpart: cur.counterpart,
            preview: remaining.isNotEmpty ? remaining.last.body : '',
            unread: cur.unread,
            lastMessageAt: remaining.isNotEmpty
                ? remaining.last.createdAt
                : cur.lastMessageAt,
            canManage: cur.canManage,
            canDelete: cur.canDelete,
            messages: remaining,
          );
        }
      });
      await _loadThreads(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    }
  }

  String _formatListTime(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    final now = DateTime.now();
    if (local.year == now.year && local.month == now.month && local.day == now.day) {
      return _hm.format(local);
    }
    return _dm.format(local);
  }

  String _roleLabel(BuildContext context, String? role) {
    String t(String k) => LocaleProvider.of(context, k);
    if (role == 'admin') return t('role.admin');
    if (role == 'guest') return t('chat.guest');
    return t('role.user');
  }

  Widget _buildInbox(BuildContext context) {
    String t(String k) => LocaleProvider.of(context, k);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText: t('chat.searchThreads'),
                        prefixIcon: const Icon(Icons.search, size: 18),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                      onChanged: (_) {
                        _searchDebounce?.cancel();
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 300),
                          () => _loadThreads(silent: true),
                        );
                      },
                      onSubmitted: (_) => _loadThreads(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _openAccountPicker,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      minimumSize: const Size(0, 40),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.add_comment_outlined, size: 16),
                    label: Text(
                      t('chat.newMessage'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final kind in const ['all', 'direct', 'support'])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(
                            kind == 'all'
                                ? t('chat.all')
                                : kind == 'direct'
                                    ? t('chat.direct')
                                    : t('chat.support'),
                          ),
                          selected: _filterType == kind && !_showArchived,
                          onSelected: (_) {
                            setState(() {
                              _filterType = kind;
                              _showArchived = false;
                            });
                            _loadThreads();
                          },
                        ),
                      ),
                    if (!widget.isAdmin)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          avatar: const Icon(Icons.support_agent_rounded, size: 16),
                          label: Text(t('chat.supportThread')),
                          onPressed: _openSupportThread,
                        ),
                      ),
                    if (widget.isAdmin)
                      ChoiceChip(
                        label: Text(t('chat.archived')),
                        selected: _showArchived,
                        onSelected: (v) {
                          setState(() => _showArchived = v);
                          _loadThreads();
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? LoadingView(message: t('common.loading'))
              : _error != null
                  ? ErrorView(message: _error!, onRetry: _loadThreads)
                  : _threads.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                t('chat.emptyInbox'),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 10),
                              ElevatedButton.icon(
                                onPressed: _openAccountPicker,
                                icon: const Icon(Icons.add, size: 16),
                                label: Text(t('chat.newMessage')),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _loadThreads,
                          child: ListView.separated(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.only(bottom: 84),
                            itemCount: _threads.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final item = _threads[i];
                              final selected = _activeId == item.id;
                              return ListTile(
                                selected: selected,
                                selectedTileColor: AppColors.tealSoft,
                                leading: UserAvatar(
                                  name: item.title,
                                  avatarPath: item.counterpart?.avatarUrl,
                                  avatarVersion: item.counterpart?.avatarVersion,
                                  size: 40,
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      _formatListTime(item.lastMessageAt),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.preview.isNotEmpty
                                          ? item.preview
                                          : item.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        _RoleChip(
                                          label: item.type == 'support'
                                              ? (item.isGuest
                                                  ? t('chat.guest')
                                                  : t('chat.support'))
                                              : _roleLabel(
                                                  context,
                                                  item.counterpart?.role,
                                                ),
                                          isSupport: item.type == 'support',
                                        ),
                                        const Spacer(),
                                        if (item.unread > 0)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: const BoxDecoration(
                                              color: AppColors.crimsonAccent,
                                              borderRadius: AppRadius.pillBorder,
                                            ),
                                            child: Text(
                                              '${item.unread}',
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                                trailing: item.canDelete
                                    ? IconButton(
                                        tooltip: t('common.delete'),
                                        onPressed: () => _deleteThread(item),
                                        constraints: const BoxConstraints.tightFor(
                                          width: 34,
                                          height: 34,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 18,
                                          color: AppColors.crimsonAccent,
                                        ),
                                      )
                                    : null,
                                onTap: () => _loadDetail(
                                  item.id,
                                  markRead: true,
                                  forceScroll: true,
                                ),
                              );
                            },
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _buildThreadStage(BuildContext context, {required bool isWide}) {
    String t(String k) => LocaleProvider.of(context, k);
    final thread = _activeThread;

    if (thread == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.forum_outlined, size: 40, color: AppColors.textMuted),
            const SizedBox(height: 10),
            Text(t('chat.selectThread'), style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: const BoxDecoration(
            color: AppColors.surfaceCard,
            border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
          ),
          child: Row(
            children: [
              if (!isWide)
                IconButton(
                  onPressed: () {
                    _detailSeq++;
                    _wireChatChannel(null);
                    setState(() {
                      _activeId = null;
                      _activeThread = null;
                    });
                  },
                  icon: const Icon(Icons.arrow_back_rounded, size: 20),
                ),
              UserAvatar(
                name: thread.title,
                avatarPath: thread.counterpart?.avatarUrl,
                avatarVersion: thread.counterpart?.avatarVersion,
                size: 36,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      thread.title,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      thread.subtitle,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (thread.canManage)
                IconButton(
                  tooltip: thread.isArchived ? t('chat.restore') : t('chat.archive'),
                  onPressed: () => _toggleArchive(thread),
                  constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    thread.isArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
                    size: 19,
                  ),
                ),
              if (thread.canDelete)
                IconButton(
                  tooltip: t('common.delete'),
                  color: AppColors.crimsonAccent,
                  onPressed: () => _deleteThread(thread),
                  constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: AppColors.canvasLight,
            child: thread.messages.isEmpty
                ? Center(
                    child: Text(
                      t('chat.placeholder'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(14),
                    itemCount: thread.messages.length,
                    itemBuilder: (_, i) {
                      final m = thread.messages[i];
                      return Align(
                        alignment: m.isMine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.78,
                          ),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: m.isMine
                                ? CrossAxisAlignment.end
                                : CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    m.isMine ? t('chat.you') : m.senderName,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _RoleChip(
                                    label: _roleLabel(context, m.senderRole),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              GestureDetector(
                                onLongPress: m.canDelete
                                    ? () => _deleteMessage(thread, m)
                                    : null,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: m.isMine
                                        ? AppColors.navyPrimary
                                        : AppColors.surfaceCard,
                                    borderRadius: BorderRadius.only(
                                      topLeft: const Radius.circular(12),
                                      topRight: const Radius.circular(12),
                                      bottomLeft: Radius.circular(m.isMine ? 12 : 3),
                                      bottomRight: Radius.circular(m.isMine ? 3 : 12),
                                    ),
                                    border: m.isMine
                                        ? null
                                        : Border.all(color: AppColors.borderSubtle),
                                  ),
                                  child: Text(
                                    m.body,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      height: 1.45,
                                      color: m.isMine
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    m.createdAt != null
                                        ? _hm.format(m.createdAt!.toLocal())
                                        : '',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                  if (m.isMine) ...[
                                    const SizedBox(width: 4),
                                    Icon(
                                      m.readAt != null
                                          ? Icons.done_all_rounded
                                          : Icons.done_rounded,
                                      size: 13,
                                      color: m.readAt != null
                                          ? AppColors.tealAccent
                                          : AppColors.textMuted,
                                    ),
                                  ],
                                  if (m.canDelete) ...[
                                    const SizedBox(width: 4),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(4),
                                      onTap: () => _deleteMessage(thread, m),
                                      child: Padding(
                                        padding: const EdgeInsets.all(2),
                                        child: Icon(
                                          Icons.delete_outline_rounded,
                                          size: 14,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(
            12,
            8,
            12,
            MediaQuery.of(context).viewInsets.bottom > 0
                ? 10
                : (MediaQuery.viewPaddingOf(context).bottom + 12).clamp(16.0, 96.0),
          ),
          decoration: const BoxDecoration(
            color: AppColors.surfaceCard,
            border: Border(top: BorderSide(color: AppColors.borderSubtle)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _composerController,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: t('chat.placeholder'),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _sending ? null : _send,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.navyPrimary,
                  foregroundColor: Colors.white,
                ),
                icon: _sending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send_rounded, size: 18),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 820;

    if (isWide) {
      return Row(
        children: [
          SizedBox(
            width: 320,
            child: Container(
              decoration: const BoxDecoration(
                color: AppColors.surfaceCard,
                border: Border(right: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: _buildInbox(context),
            ),
          ),
          Expanded(child: _buildThreadStage(context, isWide: true)),
        ],
      );
    }

    return _activeId != null
        ? _buildThreadStage(context, isWide: false)
        : Container(color: AppColors.surfaceCard, child: _buildInbox(context));
  }
}

class _RoleChip extends StatelessWidget {
  final String label;
  final bool isSupport;

  const _RoleChip({required this.label, this.isSupport = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: isSupport ? AppColors.statusWarningLight : AppColors.navySoft,
        borderRadius: AppRadius.pillBorder,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: isSupport ? AppColors.statusWarning : AppColors.navyPrimary,
        ),
      ),
    );
  }
}
