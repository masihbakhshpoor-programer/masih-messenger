import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/api_service.dart';
import '../services/install_service.dart';
import '../services/session.dart';
import '../services/ws_service.dart';
import '../theme.dart';
import '../utils/file_names.dart';
import '../widgets/gradient_avatar.dart';
import '../widgets/typing_dots.dart';
import 'media_viewer_screen.dart';

/// One conversation, Telegram-grade: app bar with back button, gradient
/// avatar, name + online/typing status, gradient bubbles with a real
/// tail, time stamps, date chips, animated typing dots and a rounded
/// input bar.
///
/// Replies (v0.2): long-press or swipe a message to quote it — the
/// quoted preview sits above the input with a cancel button, sent
/// replies carry `reply_to_id` (REST fallback and WS), and the quote
/// block on a bubble is tappable to scroll back to the original.
///
/// Read receipts (v0.2, real only): a single tick means sent to the
/// server; a DOUBLE tick means the other side read it
/// (`read_by_user_ids` from the server, never faked). Under the last
/// own message, «دیده شد» appears once it was read. The chat marks
/// itself read (`POST /chats/{id}/read`) when it opens and whenever a
/// new message arrives while it is open.
///
/// Keyboard (v0.2 fix): the list is reversed so the latest message
/// stays pinned just above the input bar, and the input bar rides
/// above the keyboard via `viewInsets` padding (no
/// `resizeToAvoidBottomInset` fighting the layout). Opening the
/// keyboard scrolls to the latest message.
///
/// Screenshot protection is NOT handled here any more: it is
/// app-wide, owned by `CaptureGuard` (see HomeShell) — the chat list
/// with its previews is protected too. This screen only shows the
/// no-photography hint icon for non-admins.
class ChatScreen extends StatefulWidget {
  final Session session;
  final ApiService api;
  final WsService ws;
  final Chat chat;

  const ChatScreen({super.key, required this.session, required this.api, required this.ws, required this.chat});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  List<ChatMessage> _messages = [];
  bool _loading = true;
  bool _typing = false;
  StreamSubscription<Map<String, dynamic>>? _sub;
  StreamSubscription<void>? _connSub;
  Timer? _typingTimer;
  final Set<int> _onlineIds = {};
  int? _otherUserId;

  /// Message being replied to (null = normal send).
  ChatMessage? _replyTo;

  /// A file is being picked → uploaded right now: the input area
  /// shows a progress row with its name (v0.3 media). The real
  /// message only appears once the server has it — no fake bubble.
  bool _uploading = false;
  String _uploadingName = '';

  /// One key per message, so tapping a quote can scroll to the
  /// original message.
  final Map<int, GlobalKey> _messageKeys = {};

  /// When the last own message was seen live (WS `read` event).
  /// Null when it was already read before this screen opened — the
  /// «دیده شد» label is then shown without a time rather than a
  /// guessed one.
  DateTime? _lastSeenAt;

  /// Non-admins are protected app-wide (CaptureGuard); the admin
  /// (Masih) is exempt by his own rule.
  bool get _protected => !widget.session.isAdmin;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.ws.events.listen(_onEvent);
    // (Re)connect catch-up (issue 6): refetch quietly, so messages
    // sent while the socket was down appear without leaving and
    // reopening the chat.
    _connSub = widget.ws.connected.listen((_) {
      if (mounted) _reload();
    });
    _focus.addListener(() {
      if (_focus.hasFocus) _scrollToLatest();
    });
  }

  /// Quiet refetch after a WS (re)connect — no spinner flash.
  Future<void> _reload() async {
    try {
      final msgs = await widget.api.listMessages(widget.chat.id);
      if (!mounted) return;
      setState(() {
        _messages = msgs;
      });
      _deriveOtherUserId();
      _scrollToLatest();
      _markRead();
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      _messages = await widget.api.listMessages(widget.chat.id);
      _deriveOtherUserId();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _loading = false);
      _scrollToLatest(jump: true);
      // Opening the chat marks the other side's messages read.
      _markRead();
    }
  }

  /// Mark all messages in this chat not sent by me as read. Silent
  /// on failure — a missed receipt never breaks the chat.
  Future<void> _markRead() async {
    try {
      await widget.api.markRead(widget.chat.id);
    } catch (_) {}
  }

  /// The other participant's user id, from real message senders.
  void _deriveOtherUserId() {
    for (final m in _messages) {
      if (m.senderUsername != widget.session.username) {
        _otherUserId = m.senderId;
        return;
      }
    }
  }

  void _onEvent(Map<String, dynamic> event) {
    if (event['type'] == 'message') {
      final msg = messageFromEvent(event);
      if (msg != null && msg.chatId == widget.chat.id) {
        setState(() {
          _messages.add(msg);
          if (msg.senderUsername != widget.session.username) _otherUserId ??= msg.senderId;
        });
        _scrollToLatest();
        // A new message arrived while the chat is open and visible:
        // mark it read right away.
        if (msg.senderUsername != widget.session.username) _markRead();
      }
    } else if (event['type'] == 'read') {
      // Real read receipt from the server: user U read everything
      // up to message M in this chat. Only our own messages up to M
      // gain U as a reader — never anything else.
      if (event['chat_id'] == widget.chat.id) {
        final readerId = event['user_id'];
        final upTo = event['up_to_message_id'];
        if (readerId is int && upTo is int && readerId != widget.session.userId) {
          setState(() {
            _messages = _messages
                .map((m) {
                  if (m.senderUsername == widget.session.username &&
                      m.id <= upTo &&
                      !m.readByUserIds.contains(readerId)) {
                    return m.copyWith(readByUserIds: [...m.readByUserIds, readerId]);
                  }
                  return m;
                })
                .toList();
            _lastSeenAt = DateTime.now();
          });
        }
      }
    } else if (event['type'] == 'typing') {
      final chatId = event['chat_id'];
      if (chatId == widget.chat.id) {
        setState(() => _typing = true);
        _typingTimer?.cancel();
        _typingTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _typing = false);
        });
      }
    } else if (event['type'] == 'presence') {
      final userId = event['user_id'];
      final online = event['online'] == true;
      // Defense in depth (the server already scopes presence to
      // chat partners only): ignore presence for anyone but this
      // chat's other participant, so a stray event can never reveal
      // another user. _otherUserId is null until the partner has
      // sent a message, which matches the subtitle logic below.
      if (userId is int && _otherUserId != null && userId == _otherUserId) {
        setState(() {
          if (online) {
            _onlineIds.add(userId);
          } else {
            _onlineIds.remove(userId);
          }
        });
      }
    }
  }

  /// With the reversed list, offset 0 IS the latest message.
  void _scrollToLatest({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      if (jump) {
        _scroll.jumpTo(_scroll.position.minScrollExtent);
      } else {
        _scroll.animateTo(
          _scroll.position.minScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Scroll the quoted original into view (tap on a quote block).
  void _scrollToMessage(int id) {
    final key = _messageKeys[id];
    final ctx = key?.currentContext;
    if (ctx == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('پیام اصلی در این لیست نیست')),
      );
      return;
    }
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      alignment: 0.5,
    );
  }

  void _startReply(ChatMessage msg) {
    setState(() => _replyTo = msg);
    _focus.requestFocus();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final replyToId = _replyTo?.id;
    _input.clear();
    setState(() => _replyTo = null);
    if (widget.ws.isConnected) {
      widget.ws.sendMessage(widget.chat.id, text, replyToId: replyToId);
    } else {
      try {
        final msg = await widget.api.sendMessage(widget.chat.id, text, replyToId: replyToId);
        setState(() => _messages.add(msg));
        _scrollToLatest();
      } on ApiException catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // ---------------------------------------------------------- media (v0.3)

  /// Auth headers for /uploads: files are member-only, so a bare
  /// URL without the Bearer token gets a 404 (server-enforced).
  Map<String, String> get _mediaHeaders => {
        if (widget.session.accessToken.isNotEmpty)
          'Authorization': 'Bearer ${widget.session.accessToken}',
      };

  String _mediaUrl(String? mediaUrl) =>
      mediaUrl == null ? '' : '${widget.session.baseUrl}$mediaUrl';

  static const _videoExts = {
    'mp4', 'mov', 'mkv', 'webm', 'avi', '3gp', 'm4v',
  };
  static const _imageExts = {
    'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'bmp',
  };

  static bool _isVideoPath(String path) =>
      _videoExts.contains(path.split('.').last.toLowerCase());
  static bool _isImagePath(String path) =>
      _imageExts.contains(path.split('.').last.toLowerCase());

  /// Attach sheet: camera photo, gallery photo/video, any file.
  void _showAttachSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera, color: AppTheme.accent),
              title: const Text('گرفتن عکس', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pickCameraPhoto();
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library, color: AppTheme.accent),
              title: const Text('عکس یا ویدیو از گالری', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pickGalleryMedia();
              },
            ),
            ListTile(
              leading: const Icon(Icons.insert_drive_file, color: AppTheme.accent),
              title: const Text('ارسال فایل', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pickFile();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickCameraPhoto() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.camera);
      if (picked == null) return; // user cancelled
      await _sendMedia(File(picked.path), 'image');
    } on PlatformException catch (e) {
      _showPermissionDenied('دوربین', e);
    }
  }

  Future<void> _pickGalleryMedia() async {
    try {
      final picked = await ImagePicker().pickMedia();
      if (picked == null) return; // user cancelled
      await _sendMedia(
        File(picked.path),
        _isVideoPath(picked.path) ? 'video' : 'image',
      );
    } on PlatformException catch (e) {
      _showPermissionDenied('گالری', e);
    }
  }

  /// Any file, no type filter — incl. `.apk` from Downloads.
  ///
  /// App-side failure #1 (v0.5 fix): for files from a document
  /// provider (e.g. an APK in Downloads) `file_picker` returns
  /// `path == null` and only `bytes` — the old code treated that as
  /// «cannot access this file» and refused to send. Now the bytes
  /// are written to a temp file under the picked display name and
  /// sent from there. The error only shows when NEITHER a path nor
  /// bytes are available.
  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(withData: true);
      if (result == null || result.files.isEmpty) return; // cancelled
      final picked = result.files.single;
      File file;
      if (picked.path != null) {
        file = File(picked.path!);
      } else if (picked.bytes != null) {
        final dir = await getTemporaryDirectory();
        file = File('${dir.path}/${sanitizeFileName(picked.name)}');
        await file.writeAsBytes(picked.bytes!);
      } else {
        _snack('نمی‌توان به این فایل دسترسی پیدا کرد');
        return;
      }
      final type = _isVideoPath(picked.name)
          ? 'video'
          : _isImagePath(picked.name)
              ? 'image'
              : 'file';
      await _sendMedia(file, type, displayName: picked.name);
    } on PlatformException catch (e) {
      _showPermissionDenied('فایل‌ها', e);
    }
  }

  /// image_picker reports a denied permission as a PlatformException
  /// (camera_access_denied / photo_access_denied / ...). Tell the
  /// user how to fix it in settings; any other picker failure is
  /// still surfaced, so a real error is never silent.
  void _showPermissionDenied(String what, PlatformException e) {
    final code = e.code;
    if (code.contains('denied') ||
        code.contains('restricted') ||
        code.contains('permanently_denied')) {
      _snack('دسترسی به $what رد شد — از تنظیمات برنامه، دسترسی را فعال کنید');
    } else {
      _snack('خطا در انتخاب فایل: ${e.message ?? e.code}');
    }
  }

  /// Pick → upload → send. Content is the typed caption for
  /// images/videos (empty when none — the server only requires
  /// content for text) and the filename for files, so a file bubble
  /// shows its name. Sends over WS when connected, REST otherwise
  /// (mirrors [_send]). Uploads have no client-side size limit;
  /// the server is the only gate (disk-full floor).
  ///
  /// v0.5: the upload's ORIGINAL filename goes out as `file_name`
  /// on both paths (server's name first, the picked display name
  /// as fallback), so the receiver's message carries the real name
  /// and the download can be saved under it.
  Future<void> _sendMedia(File file, String messageType, {String? displayName}) async {
    final name = displayName ?? file.uri.pathSegments.last;
    final caption = _input.text.trim();
    final replyToId = _replyTo?.id;
    final content = messageType == 'file' ? name : caption;
    setState(() {
      _uploading = true;
      _uploadingName = name;
    });
    try {
      final upload = await widget.api.uploadFile(file);
      if (!mounted) return;
      final fileName = upload.originalFilename.isNotEmpty ? upload.originalFilename : name;
      _input.clear();
      setState(() {
        _replyTo = null;
        _uploading = false;
      });
      if (widget.ws.isConnected) {
        widget.ws.sendMessage(
          widget.chat.id,
          content,
          replyToId: replyToId,
          messageType: messageType,
          mediaUrl: upload.mediaUrl,
          fileName: fileName,
        );
      } else {
        final msg = await widget.api.sendMessage(
          widget.chat.id,
          content,
          replyToId: replyToId,
          messageType: messageType,
          mediaUrl: upload.mediaUrl,
          fileName: fileName,
        );
        if (!mounted) return;
        setState(() => _messages.add(msg));
        _scrollToLatest();
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  /// Download a file message to the temp dir and open it with the
  /// system's viewer. The GET carries the Bearer token (member-only
  /// on the server); the file never leaves the device except through
  /// the viewer the user chose.
  ///
  /// v0.5: the file is saved under its ORIGINAL name
  /// (`file_name`, else the file-message content, else the stored
  /// basename with the uuid prefix stripped) — never under the
  /// uuid-prefixed stored name, so an APK keeps its real name and
  /// can be installed. The name is sanitized first (no path
  /// separators, no `..`).
  ///
  /// v0.5 APK gate: Android refuses to install an APK opened by an
  /// app that may not install unknown apps. For `.apk` files the
  /// app checks first; when not allowed it shows a dialog that
  /// opens the exact per-app «نصب برنامه‌های ناشناس» Settings
  /// page, instead of handing the user a dead installer prompt.
  /// The download/open stays inside the chat flow, under the
  /// app-wide FLAG_SECURE for non-admins.
  Future<void> _downloadAndOpen(ChatMessage msg) async {
    final mediaUrl = msg.mediaUrl;
    if (mediaUrl == null) return;
    final safeName = deriveDownloadName(
      fileName: msg.fileName,
      content: msg.content,
      messageType: msg.messageType,
      mediaUrl: mediaUrl,
    );
    try {
      final res = await http.get(
        Uri.parse(_mediaUrl(mediaUrl)),
        headers: _mediaHeaders,
      );
      if (res.statusCode != 200) {
        _snack('دانلود فایل ناموفق بود');
        return;
      }
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$safeName');
      await file.writeAsBytes(res.bodyBytes);
      if (isApkName(safeName)) {
        final allowed = await InstallService().canRequestInstalls();
        if (!allowed) {
          if (!mounted) return;
          await _showInstallBlockedDialog();
          return;
        }
      }
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) {
        _snack('نمی‌توان این فایل را باز کرد');
      }
    } catch (_) {
      _snack('دانلود فایل ناموفق بود');
    }
  }

  /// APK install is blocked: Android has not allowed this app to
  /// install unknown apps. Point the user at the exact Settings
  /// page for Masih Messenger; the download itself already
  /// succeeded, so after allowing it they can tap the tile again.
  Future<void> _showInstallBlockedDialog() async {
    final open = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('نصب برنامه ممکن نیست'),
        content: const Text(
          'برای نصب این فایل (APK) باید «نصب برنامه‌های ناشناس» را '
          'برای Masih Messenger فعال کنید.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('بعداً'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('باز کردن تنظیمات'),
          ),
        ],
      ),
    );
    if (open == true) {
      await InstallService().openUnknownSourcesSettings();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _connSub?.cancel();
    _typingTimer?.cancel();
    _focus.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _timeOf(DateTime? at) {
    if (at == null) return '';
    return '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  }

  String _dayLabel(DateTime at) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    if (day == today) return 'امروز';
    if (day == today.subtract(const Duration(days: 1))) return 'دیروز';
    return '${at.year}/${at.month.toString().padLeft(2, '0')}/${at.day.toString().padLeft(2, '0')}';
  }

  /// Message rows with date chips between days, plus a live typing
  /// bubble at the end while the other side is typing, plus the
  /// «دیده شد» line under the last own message once it was read.
  /// Built oldest-first; the reversed ListView flips the display.
  List<Widget> _messageWidgets() {
    final items = <Widget>[];
    DateTime? currentDay;
    ChatMessage? lastOwn;
    for (final msg in _messages) {
      if (msg.senderUsername == widget.session.username) lastOwn = msg;
      final at = msg.createdAt;
      if (at != null) {
        final day = DateTime(at.year, at.month, at.day);
        if (currentDay != day) {
          currentDay = day;
          items.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withOpacity(0.05)),
                  ),
                  child: Text(
                    _dayLabel(at),
                    style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          );
        }
      }
      items.add(_bubble(msg));
    }
    // «دیده شد» under the last own message — only when the server
    // really said it was read (read_by_user_ids non-empty).
    if (lastOwn != null && lastOwn.isRead) {
      final seenText = _lastSeenAt != null
          ? 'دیده شد • ${_timeOf(_lastSeenAt)}'
          : 'دیده شد';
      items.add(
        Padding(
          padding: const EdgeInsets.only(top: 4, left: 16),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              seenText,
              style: TextStyle(color: AppTheme.accent.withOpacity(0.85), fontSize: 12),
            ),
          ),
        ),
      );
    }
    if (_typing) {
      items.add(
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppTheme.incomingBubble,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const TypingDots(),
          ),
        ),
      );
    }
    return items;
  }

  /// Swipe (either direction) or long-press starts a reply. The
  /// swipe never dismisses anything — `confirmDismiss` always
  /// returns false, so the bubble snaps back after the gesture.
  Widget _bubble(ChatMessage msg) {
    final key = _messageKeys.putIfAbsent(msg.id, () => GlobalKey());
    return Dismissible(
      key: ValueKey('dismiss-${msg.id}'),
      direction: DismissDirection.horizontal,
      confirmDismiss: (_) async {
        _startReply(msg);
        return false;
      },
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: const Icon(Icons.reply, color: AppTheme.accent),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: const Icon(Icons.reply, color: AppTheme.accent),
      ),
      child: GestureDetector(
        key: key,
        onLongPress: () => _startReply(msg),
        child: Align(
          alignment: msg.senderUsername == widget.session.username
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.78,
            ),
            child: CustomPaint(
              painter: _BubblePainter(mine: msg.senderUsername == widget.session.username),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 9, 13, 8),
                child: Column(
                  crossAxisAlignment: msg.senderUsername == widget.session.username
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (msg.replyTo != null) _quoteBlock(msg.replyTo!),
                    if (msg.senderUsername != widget.session.username &&
                        widget.chat.type == 'group')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          msg.senderUsername,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppTheme.accentLight,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (msg.messageType != 'text' && msg.mediaUrl != null)
                      _mediaContent(msg),
                    // Caption for image/video (hidden when empty);
                    // a file bubble already shows its name in the
                    // file tile below, so its content is not repeated.
                    if (msg.messageType != 'file' && msg.content.isNotEmpty)
                      Text(
                        msg.content,
                        style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.45),
                      ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _timeOf(msg.createdAt),
                          style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 11),
                        ),
                        if (msg.senderUsername == widget.session.username) ...[
                          const SizedBox(width: 4),
                          // Single tick = sent to the server.
                          // Double tick = the other side really read
                          // it (server's read_by_user_ids). Never
                          // faked: an empty list shows one tick.
                          Icon(
                            msg.isRead ? Icons.done_all : Icons.done,
                            size: 15,
                            color: msg.isRead
                                ? AppTheme.accent
                                : Colors.white.withOpacity(0.85),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Media part of a bubble (v0.3). Image → thumbnail, tap for the
  /// full-screen viewer; video → play tile, tap for the in-app
  /// player; file → name tile, tap downloads + opens. Reply quote,
  /// time and ticks are rendered by [_bubble] around this, so they
  /// work on media bubbles exactly like on text ones.
  Widget _mediaContent(ChatMessage msg) {
    final url = _mediaUrl(msg.mediaUrl);
    switch (msg.messageType) {
      case 'image':
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: GestureDetector(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => MediaViewerScreen(
                  imageUrl: url,
                  headers: _mediaHeaders,
                  title: msg.content,
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.network(
                url,
                headers: _mediaHeaders,
                width: 220,
                height: 180,
                fit: BoxFit.cover,
                loadingBuilder: (ctx, child, progress) => progress == null
                    ? child
                    : const SizedBox(
                        width: 220,
                        height: 180,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                errorBuilder: (ctx, err, stack) => Container(
                  width: 220,
                  height: 120,
                  color: Colors.black26,
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.broken_image, color: Colors.white70),
                      SizedBox(height: 4),
                      Text(
                        'بارگذاری عکس ناموفق بود',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      case 'video':
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: GestureDetector(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => VideoPlayerScreen(
                  videoUrl: url,
                  headers: _mediaHeaders,
                  title: msg.content,
                ),
              ),
            ),
            child: Container(
              width: 220,
              height: 140,
              decoration: BoxDecoration(
                color: Colors.black45,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Stack(
                alignment: Alignment.center,
                children: [
                  Icon(Icons.play_circle_fill, size: 56, color: Colors.white),
                  Positioned(
                    bottom: 8,
                    right: 10,
                    child: Text(
                      'ویدیو',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      default: // 'file'
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: InkWell(
            onTap: () => _downloadAndOpen(msg),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.22),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.insert_drive_file, color: Colors.white, size: 28),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      // v0.5: show the original filename
                      // (`file_name`); content already is the
                      // filename for file messages, so it is the
                      // fallback for pre-v0.5 messages.
                      (msg.fileName != null && msg.fileName!.isNotEmpty)
                          ? msg.fileName!
                          : msg.content.isNotEmpty
                              ? msg.content
                              : 'فایل',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.download, color: Colors.white70, size: 20),
                ],
              ),
            ),
          ),
        );
    }
  }

  /// Quoted block on a reply bubble. Tapping it scrolls to the
  /// original message.
  Widget _quoteBlock(ReplyRef reply) {
    final mine = reply.senderUsername == widget.session.username;
    return GestureDetector(
      onTap: () => _scrollToMessage(reply.id),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.22),
          borderRadius: BorderRadius.circular(10),
          border: Border(
            right: BorderSide(color: AppTheme.accent.withOpacity(0.9), width: 3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              mine ? 'شما' : reply.senderUsername,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.accentLight,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              reply.content,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  /// Reply-mode bar above the input: quoted preview + cancel.
  Widget _replyBar() {
    final target = _replyTo;
    if (target == null) return const SizedBox.shrink();
    final mine = target.senderUsername == widget.session.username;
    return Container(
      color: AppTheme.panel,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppTheme.field,
          borderRadius: BorderRadius.circular(12),
          border: const Border(
            right: BorderSide(color: AppTheme.accent, width: 3),
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.reply, size: 18, color: AppTheme.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    mine ? 'پاسخ به خودتان' : 'پاسخ به ${target.senderUsername}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.accentLight,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    target.content,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white.withOpacity(0.75), fontSize: 13),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 19, color: AppTheme.textSecondary),
              tooltip: 'لغو پاسخ',
              onPressed: () => setState(() => _replyTo = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _subtitle() {
    if (_typing) {
      return const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'در حال نوشتن',
            style: TextStyle(fontSize: 12, color: AppTheme.accent),
          ),
          SizedBox(width: 6),
          TypingDots(),
        ],
      );
    }
    if (_otherUserId != null && _onlineIds.contains(_otherUserId)) {
      return const Text(
        'آنلاین',
        style: TextStyle(fontSize: 12, color: AppTheme.accent),
      );
    }
    if (widget.chat.type == 'group') {
      return Text(
        '${widget.chat.memberUsernames.length} عضو',
        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
      );
    }
    return const Text(
      'چت خصوصی',
      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.chat.displayTitle(widget.session.username);
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      // The keyboard is handled by the viewInsets padding below, not
      // by Scaffold resizing — resizeToAvoidBottomInset must stay
      // false or the two mechanisms fight and the input ends up
      // behind the keyboard.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        backgroundColor: AppTheme.panel,
        automaticallyImplyLeading: false,
        leadingWidth: canPop ? 96 : 56,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canPop)
              IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'بازگشت',
                onPressed: () => Navigator.of(context).pop(),
              ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: GradientAvatar(name: title, radius: 20),
            ),
          ],
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            _subtitle(),
          ],
        ),
        // Non-admins see that capturing is disabled in the whole app.
        actions: _protected
            ? const [
                Padding(
                  padding: EdgeInsets.only(left: 12),
                  child: Tooltip(
                    message: 'اسکرین‌شات و ضبط در کل برنامه غیرفعال است',
                    child: Icon(Icons.no_photography, color: AppTheme.textSecondary),
                  ),
                ),
              ]
            : null,
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? _ChatEmptyState(title: title)
                    : ListView(
                        controller: _scroll,
                        // Reversed: the latest message is pinned at
                        // the bottom, just above the input bar, and
                        // opening the keyboard cannot push the input
                        // behind it — the list shrinks from the top.
                        reverse: true,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        children: _messageWidgets().reversed.toList(),
                      ),
          ),
          _replyBar(),
          // Upload progress row (v0.3 media): shown while a picked
          // file is uploading, so the user sees the send is in
          // flight instead of a silent input bar.
          if (_uploading)
            Container(
              color: AppTheme.panel,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'در حال ارسال $_uploadingName…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // The input bar rides above the keyboard: its bottom
          // padding follows MediaQuery viewInsets, so it is never
          // covered by the keyboard. SafeArea keeps it off the
          // system gesture bar when the keyboard is closed.
          AnimatedPadding(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
            child: SafeArea(
              top: false,
              child: Container(
                color: AppTheme.panel,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Row(
                  children: [
                    // Attach (v0.3 media): first child of the RTL row,
                    // so it sits at the right end, before the field.
                    IconButton(
                      icon: const Icon(
                        Icons.attach_file,
                        color: AppTheme.textSecondary,
                      ),
                      tooltip: 'ارسال عکس، ویدیو یا فایل',
                      onPressed: _uploading ? null : _showAttachSheet,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        onChanged: (_) => widget.ws.sendTyping(widget.chat.id),
                        onSubmitted: (_) => _send(),
                        onTap: () {
                          // The keyboard animates in after the tap;
                          // scroll once it has had time to open.
                          Future.delayed(const Duration(milliseconds: 300),
                              _scrollToLatest);
                        },
                        minLines: 1,
                        maxLines: 4,
                        decoration: InputDecoration(
                          hintText: 'پیام بنویسید…',
                          hintStyle: const TextStyle(color: AppTheme.textMuted),
                          filled: true,
                          fillColor: AppTheme.field,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        gradient: AppTheme.brand,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.accent.withOpacity(0.4),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _send,
                          child: const Center(
                            child: _SendIcon(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Send arrow, mirrored for the RTL layout (the plane points left,
/// as in Persian Telegram).
class _SendIcon extends StatelessWidget {
  const _SendIcon();

  @override
  Widget build(BuildContext context) {
    return Transform.flip(
      flipX: true,
      child: const Icon(Icons.send, color: Colors.white, size: 22),
    );
  }
}

/// Telegram-like bubble: rounded rectangle with a small tail on the
/// sender's side, filled with the outgoing gradient or the incoming
/// solid colour, plus a soft drop shadow.
class _BubblePainter extends CustomPainter {
  final bool mine;
  const _BubblePainter({required this.mine});

  @override
  void paint(Canvas canvas, Size size) {
    const r = 17.0;
    const tailR = 5.0;
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    final rrect = RRect.fromRectAndCorners(
      rect,
      topLeft: const Radius.circular(r),
      topRight: const Radius.circular(r),
      bottomLeft: Radius.circular(mine ? r : tailR),
      bottomRight: Radius.circular(mine ? tailR : r),
    );
    final paint = Paint();
    if (mine) {
      paint.shader = AppTheme.outgoingBubble
          .createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    } else {
      paint.color = AppTheme.incomingBubble;
    }
    canvas.drawShadow(Path()..addRRect(rrect), Colors.black.withOpacity(0.3), 4, false);
    canvas.drawRRect(rrect, paint);
    // Small tail triangle at the bottom corner on the sender's side.
    final tail = Path();
    if (mine) {
      tail.moveTo(size.width - 17, size.height - 1);
      tail.lineTo(size.width - 3, size.height - 1);
      tail.lineTo(size.width - 3, size.height - 9);
    } else {
      tail.moveTo(17, size.height - 1);
      tail.lineTo(3, size.height - 1);
      tail.lineTo(3, size.height - 9);
    }
    tail.close();
    canvas.drawPath(tail, paint);
  }

  @override
  bool shouldRepaint(_BubblePainter old) => old.mine != mine;
}

/// Designed empty chat state — never a bare grey line.
class _ChatEmptyState extends StatelessWidget {
  final String title;
  const _ChatEmptyState({required this.title});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GradientAvatar(name: title, radius: 44),
            const SizedBox(height: 18),
            Text(title, style: AppTheme.title),
            const SizedBox(height: 8),
            const Text(
              'هنوز پیامی نیست\nاولین پیام را بفرستید',
              textAlign: TextAlign.center,
              style: AppTheme.subtitle,
            ),
          ],
        ),
      ),
    );
  }
}
