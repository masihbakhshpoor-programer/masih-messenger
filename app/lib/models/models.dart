// API models shared by every screen. Field names match the FastAPI
// schemas in server/app/schemas.py exactly.

class AppUser {
  final int id;
  final String username;
  final String displayName;

  /// Server-side admin flag (`User.is_admin`, from `/auth/me`).
  /// Screenshot/record protection is gated on this — never on a
  /// hardcoded username. Masih's account is the admin.
  final bool isAdmin;

  const AppUser({
    required this.id,
    required this.username,
    required this.displayName,
    this.isAdmin = false,
  });

  factory AppUser.fromJson(Map<String, dynamic> json) {
    final raw = json['is_admin'];
    final admin = raw == true || raw == 1 || raw == '1' || raw == 'true';
    return AppUser(
      id: json['id'] as int,
      username: json['username'] as String,
      displayName: (json['display_name'] as String?) ?? (json['username'] as String),
      isAdmin: admin,
    );
  }
}

class Chat {
  final int id;
  final String type; // 'private' | 'group'
  final String? title;
  final List<String> memberUsernames;
  final String? lastMessage;
  final DateTime? lastMessageAt;

  const Chat({
    required this.id,
    required this.type,
    this.title,
    this.memberUsernames = const [],
    this.lastMessage,
    this.lastMessageAt,
  });

  factory Chat.fromJson(Map<String, dynamic> json) => Chat(
        id: json['id'] as int,
        type: json['type'] as String,
        title: json['title'] as String?,
        memberUsernames: (json['member_usernames'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        lastMessage: json['last_message'] as String?,
        lastMessageAt: json['last_message_at'] == null
            ? null
            : DateTime.tryParse(json['last_message_at'] as String),
      );

  /// In-place chat-list update from a live WS message (issue 6):
  /// refresh the row's last message + time without a REST round-trip.
  Chat copyWith({String? lastMessage, DateTime? lastMessageAt}) => Chat(
        id: id,
        type: type,
        title: title,
        memberUsernames: memberUsernames,
        lastMessage: lastMessage ?? this.lastMessage,
        lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      );

  /// Display title: group title, otherwise the other participant.
  String displayTitle(String myUsername) {
    if (type == 'group') return title ?? 'گروه';
    final other = memberUsernames.where((u) => u != myUsername).toList();
    return other.isNotEmpty ? other.first : 'چت';
  }
}

/// Quoted message embedded in a reply (v0.2 `MessageOut.reply_to`).
/// Content is truncated to 200 chars server-side.
class ReplyRef {
  final int id;
  final String senderUsername;
  final String content;
  final String messageType;

  const ReplyRef({
    required this.id,
    required this.senderUsername,
    required this.content,
    required this.messageType,
  });

  factory ReplyRef.fromJson(Map<String, dynamic> json) => ReplyRef(
        id: json['id'] as int,
        senderUsername: (json['sender_username'] as String?) ?? '',
        content: (json['content'] as String?) ?? '',
        messageType: (json['message_type'] as String?) ?? 'text',
      );
}

class ChatMessage {
  final int id;
  final int chatId;
  final int senderId;
  final String senderUsername;
  final String messageType; // 'text' | 'image' | 'video' | 'file'
  final String content; // text body; caption for image/video (may be
  // empty); the filename for a file message
  final String? mediaUrl; // '/uploads/<name>' for media messages
  final DateTime? createdAt;

  /// v0.5: the ORIGINAL filename of an uploaded file (server's
  /// `file_name`), e.g. `MasihMessenger.apk`. Only set on media
  /// messages; null on old (pre-v0.5) payloads. The download flow
  /// saves the file under this name — never under the uuid-prefixed
  /// stored name — so an APK keeps its name and can be installed.
  final String? fileName;

  /// v0.2: the message this one replies to (null when not a reply).
  final ReplyRef? replyTo;

  /// v0.2: user ids (excluding the sender) that have read this
  /// message. Empty means sent-but-not-read — never faked.
  final List<int> readByUserIds;

  const ChatMessage({
    required this.id,
    required this.chatId,
    required this.senderId,
    required this.senderUsername,
    required this.messageType,
    required this.content,
    this.mediaUrl,
    this.fileName,
    this.createdAt,
    this.replyTo,
    this.readByUserIds = const [],
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as int,
        chatId: json['chat_id'] as int,
        senderId: json['sender_id'] as int,
        senderUsername: (json['sender_username'] as String?) ?? '',
        messageType: (json['message_type'] as String?) ?? 'text',
        content: (json['content'] as String?) ?? '',
        mediaUrl: json['media_url'] as String?,
        fileName: json['file_name'] as String?,
        createdAt: json['created_at'] == null
            ? null
            : DateTime.tryParse(json['created_at'] as String),
        replyTo: json['reply_to'] == null
            ? null
            : ReplyRef.fromJson(json['reply_to'] as Map<String, dynamic>),
        readByUserIds: (json['read_by_user_ids'] as List<dynamic>? ?? [])
            .map((e) => e is int ? e : int.tryParse(e.toString()) ?? -1)
            .where((e) => e >= 0)
            .toList(),
      );

  /// True when at least one other user has read this message (the
  /// server never includes the sender in `read_by_user_ids`, so a
  /// non-empty list is a real read receipt, never a guess).
  bool get isRead => readByUserIds.isNotEmpty;

  /// Chat-list preview: the caption when there is one, otherwise a
  /// short label for a caption-less media message. The server sends
  /// the same labels as `last_message` (see `_chat_out` in
  /// server/app/main.py); the chat list uses this for live WS
  /// messages, which arrive before any REST refetch.
  String get previewText {
    if (content.trim().isNotEmpty) return content;
    return switch (messageType) {
      'image' => '📷 عکس',
      'video' => '🎥 ویدیو',
      'file' => '📎 فایل',
      _ => '',
    };
  }

  ChatMessage copyWith({List<int>? readByUserIds, String? fileName}) => ChatMessage(
        id: id,
        chatId: chatId,
        senderId: senderId,
        senderUsername: senderUsername,
        messageType: messageType,
        content: content,
        mediaUrl: mediaUrl,
        fileName: fileName ?? this.fileName,
        createdAt: createdAt,
        replyTo: replyTo,
        readByUserIds: readByUserIds ?? this.readByUserIds,
      );
}
