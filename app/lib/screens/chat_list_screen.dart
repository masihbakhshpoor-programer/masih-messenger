import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import '../services/session.dart';
import '../theme.dart';
import '../widgets/app_drawer.dart';
import '../widgets/gradient_avatar.dart';
import 'admin_users_screen.dart';

/// Telegram-like chat list with a real side drawer (profile header +
/// icon menu), rich chat rows with gradient avatars, unread pills,
/// search, pull-to-refresh and a designed empty state.
///
/// Privacy rule (2026-12-07): a regular user only ever chats with the
/// admin — the new-chat flow opens their chat with the admin directly
/// and there is no user search or group creation for them. The admin
/// keeps the full new-chat dialog plus the user-management screen.
class ChatListScreen extends StatefulWidget {
  final Session session;
  final ApiService api;
  final ValueChanged<Chat> onOpenChat;
  final Chat? selectedChat;
  final VoidCallback onLogout;

  /// Unread counts per chat id (client-side, from live WS messages
  /// received while the chat was not open). Owned by HomeShell.
  final Map<int, int> unreadCounts;

  /// Bumped by HomeShell when the WS (re)connects, so the list
  /// refetches (catch-up for messages sent while offline).
  final ValueNotifier<int>? refreshSignal;

  /// Latest live WS message for a chat that is not open: applied to
  /// the matching row in place (last message + time), with no REST
  /// round-trip. A message for a chat the list does not know yet
  /// falls back to a quiet reload.
  final ValueNotifier<ChatMessage?>? latestMessageSignal;

  const ChatListScreen({
    super.key,
    required this.session,
    required this.api,
    required this.onOpenChat,
    this.selectedChat,
    required this.onLogout,
    this.unreadCounts = const {},
    this.refreshSignal,
    this.latestMessageSignal,
  });

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  List<Chat> _chats = [];
  bool _loading = true;
  String? _error;
  String _query = '';
  bool _openingAdminChat = false;

  bool get _isAdmin => widget.session.isAdmin;

  @override
  void initState() {
    super.initState();
    _load();
    widget.refreshSignal?.addListener(_loadQuiet);
    widget.latestMessageSignal?.addListener(_onLatestMessage);
    NotificationService.openChatRequest.addListener(_onOpenChatRequest);
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_loadQuiet);
    widget.latestMessageSignal?.removeListener(_onLatestMessage);
    NotificationService.openChatRequest.removeListener(_onOpenChatRequest);
    super.dispose();
  }

  /// Apply a live WS message to its row in place (last message +
  /// time), with no REST round-trip. Unknown chat → quiet reload,
  /// so a brand-new chat (e.g. the admin just wrote first) appears.
  void _onLatestMessage() {
    final msg = widget.latestMessageSignal?.value;
    if (msg == null) return;
    final index = _chats.indexWhere((c) => c.id == msg.chatId);
    if (index < 0) {
      _loadQuiet();
      return;
    }
    setState(() {
      _chats[index] = _chats[index].copyWith(
        // A caption-less media message has empty content; show its
        // label (📷 عکس / 🎥 ویدیو / 📎 فایل) instead of a blank row.
        lastMessage: msg.previewText,
        lastMessageAt: msg.createdAt,
      );
    });
  }

  /// A notification was tapped: open that chat once it is in the
  /// list (it may arrive before the list finished loading, so this
  /// is also checked after every load).
  void _onOpenChatRequest() {
    final id = NotificationService.openChatRequest.value;
    if (id == null) return;
    for (final chat in _chats) {
      if (chat.id == id) {
        NotificationService.openChatRequest.value = null;
        widget.onOpenChat(chat);
        return;
      }
    }
  }

  /// After a load, honour a pending notification-tap request.
  void _drainOpenChatRequest() {
    if (NotificationService.openChatRequest.value != null) {
      _onOpenChatRequest();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _chats = await widget.api.listChats();
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'دریافت چت‌ها ناموفق بود';
    } finally {
      if (mounted) setState(() => _loading = false);
      _drainOpenChatRequest();
    }
  }

  /// Background refresh (new live message): no spinner flash.
  Future<void> _loadQuiet() async {
    try {
      final chats = await widget.api.listChats();
      if (mounted) setState(() => _chats = chats);
    } catch (_) {}
  }

  List<Chat> get _visible {
    if (_query.isEmpty) return _chats;
    final q = _query.toLowerCase();
    return _chats
        .where((c) => c.displayTitle(widget.session.username).toLowerCase().contains(q))
        .toList();
  }

  /// Admin: ask for a username and open a private chat with them.
  Future<void> _newChatAsAdmin() async {
    final controller = TextEditingController();
    final username = await showDialog<String>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AppTheme.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.chat_bubble_outline, color: AppTheme.accent),
                  SizedBox(width: 10),
                  Text('چت جدید', style: AppTheme.title),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                textDirection: TextDirection.ltr,
                autofocus: true,
                decoration: AppTheme.fieldDecoration(
                  label: 'نام کاربری طرف مقابل',
                  icon: Icons.person_outline,
                  ltr: true,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('لغو'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AppTheme.gradientButton(
                      height: 44,
                      label: 'شروع چت',
                      onPressed: () =>
                          Navigator.pop(context, controller.text.trim()),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (username == null || username.isEmpty) return;
    try {
      final chat = await widget.api.createPrivateChat(username);
      await _load();
      widget.onOpenChat(chat);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    }
  }

  /// Regular user: there is only one possible chat — with the admin.
  /// Opens it (creating it first if needed). No username is asked for
  /// and none is hardcoded: the admin comes from the server.
  Future<void> _openAdminChat() async {
    if (_openingAdminChat) return;
    setState(() => _openingAdminChat = true);
    try {
      final admins = await widget.api.listAdmins();
      if (admins.isEmpty) throw const ApiException('مدیر یافت نشد');
      final chat = await widget.api.createPrivateChat(admins.first.username);
      await _load();
      widget.onOpenChat(chat);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _openingAdminChat = false);
    }
  }

  void _openUserManagement() {
    Navigator.of(context).push(
      slideRoute(
        AdminUsersScreen(session: widget.session, api: widget.api),
      ),
    );
  }

  void _showAbout() {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AppTheme.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: const BoxDecoration(
                  gradient: AppTheme.brand,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.send, size: 34, color: Colors.white),
              ),
              const SizedBox(height: 16),
              const Text('Masih Messenger', style: AppTheme.title),
              const SizedBox(height: 6),
              const Text(
                'پیام‌رسان خصوصی روی سرور خودتان\nنسخه ۰٫۱٫۰',
                textAlign: TextAlign.center,
                style: AppTheme.subtitle,
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: AppTheme.gradientButton(
                  height: 44,
                  label: 'باشه',
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime? at) {
    if (at == null) return '';
    final now = DateTime.now();
    final time =
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    if (day == today) return time;
    if (day == today.subtract(const Duration(days: 1))) return 'دیروز';
    return '${at.year}/${at.month.toString().padLeft(2, '0')}/${at.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final chats = _visible;
    final totalUnread =
        widget.unreadCounts.values.fold<int>(0, (a, b) => a + b);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      drawer: AppDrawer(
        session: widget.session,
        onNewChat: _isAdmin ? _newChatAsAdmin : _openAdminChat,
        onManageUsers: _openUserManagement,
        onAbout: _showAbout,
        onLogout: widget.onLogout,
      ),
      appBar: AppBar(
        backgroundColor: AppTheme.panel,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Masih Messenger'),
            Text(
              totalUnread > 0
                  ? '$totalUnread پیام خوانده‌نشده'
                  : _chats.isEmpty
                      ? 'پیام‌رسان خصوصی'
                      : '${_chats.length} چت',
              style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
            ),
          ],
        ),
        actions: [
          // Non-admins: capturing is disabled in the whole app
          // (CaptureGuard) — the chat list included.
          if (!_isAdmin)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Tooltip(
                message: 'اسکرین‌شات و ضبط در کل برنامه غیرفعال است',
                child: Icon(Icons.no_photography, color: AppTheme.textSecondary),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _load,
            tooltip: 'تازه‌سازی',
          ),
        ],
      ),
      floatingActionButton: Container(
        decoration: BoxDecoration(
          gradient: AppTheme.brand,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppTheme.accent.withOpacity(0.4),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: FloatingActionButton(
          onPressed: _isAdmin ? _newChatAsAdmin : _openAdminChat,
          tooltip: _isAdmin ? 'چت جدید' : 'چت با مدیر',
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: _openingAdminChat
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.edit, color: Colors.white),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: TextField(
              onChanged: (v) => setState(() => _query = v.trim()),
              decoration: InputDecoration(
                hintText: 'جستجو در چت‌ها',
                hintStyle: const TextStyle(color: AppTheme.textMuted),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                filled: true,
                fillColor: AppTheme.field,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _ErrorState(message: _error!, onRetry: _load)
                    : chats.isEmpty
                        ? _EmptyState(
                            isAdmin: _isAdmin,
                            hasQuery: _query.isNotEmpty,
                            onAction: _isAdmin
                                ? _newChatAsAdmin
                                : _openAdminChat,
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            color: AppTheme.accent,
                            backgroundColor: AppTheme.panel,
                            child: ListView.separated(
                              itemCount: chats.length,
                              separatorBuilder: (_, __) => const Divider(
                                height: 1,
                                indent: 80,
                                endIndent: 12,
                              ),
                              itemBuilder: (context, index) {
                                final chat = chats[index];
                                final title = chat.displayTitle(
                                  widget.session.username,
                                );
                                final selected =
                                    widget.selectedChat?.id == chat.id;
                                final unread =
                                    widget.unreadCounts[chat.id] ?? 0;
                                return _ChatRow(
                                  chat: chat,
                                  title: title,
                                  selected: selected,
                                  unread: unread,
                                  timeText: _formatTime(chat.lastMessageAt),
                                  onTap: () => widget.onOpenChat(chat),
                                );
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}

class _ChatRow extends StatelessWidget {
  final Chat chat;
  final String title;
  final bool selected;
  final int unread;
  final String timeText;
  final VoidCallback onTap;

  const _ChatRow({
    required this.chat,
    required this.title,
    required this.selected,
    required this.unread,
    required this.timeText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppTheme.accent.withOpacity(0.14)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              GradientAvatar(name: title, radius: 27),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timeText,
                          style: TextStyle(
                            fontSize: 12,
                            color: unread > 0
                                ? AppTheme.accent
                                : AppTheme.textMuted,
                            fontWeight: unread > 0
                                ? FontWeight.w700
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chat.lastMessage ?? (chat.type == 'group' ? 'گروه' : 'چت خصوصی'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        if (unread > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              gradient: AppTheme.brand,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              unread > 99 ? '99+' : '$unread',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Designed empty state — never a bare grey line.
class _EmptyState extends StatelessWidget {
  final bool isAdmin;
  final bool hasQuery;
  final VoidCallback onAction;

  const _EmptyState({
    required this.isAdmin,
    required this.hasQuery,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    if (hasQuery) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, size: 56, color: AppTheme.textMuted),
            SizedBox(height: 12),
            Text('چتی با این نام پیدا نشد', style: AppTheme.title),
          ],
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                gradient: AppTheme.brand,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.accent.withOpacity(0.35),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Icon(
                Icons.chat_bubble_outline,
                size: 44,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 20),
            const Text('هنوز چتی نیست', style: AppTheme.title),
            const SizedBox(height: 8),
            Text(
              isAdmin
                  ? 'اولین چت را شروع کنید؛ هر کاربر فقط با شما چت می‌کند.'
                  : 'با مدیر چت کنید؛ پیام‌های شما فقط برای مدیر دیده می‌شود.',
              textAlign: TextAlign.center,
              style: AppTheme.subtitle,
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: 200,
              child: AppTheme.gradientButton(
                label: isAdmin ? 'چت جدید' : 'چت با مدیر',
                onPressed: onAction,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 56, color: AppTheme.textMuted),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: AppTheme.title),
            const SizedBox(height: 20),
            SizedBox(
              width: 200,
              child: AppTheme.gradientButton(
                label: 'تلاش دوباره',
                onPressed: onRetry,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
