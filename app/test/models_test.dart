import 'package:flutter_test/flutter_test.dart';
import 'package:masih_messenger/models/models.dart';

void main() {
  group('ChatMessage v0.2 fields', () {
    test('parses reply_to and read_by_user_ids', () {
      final msg = ChatMessage.fromJson({
        'id': 10,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'text',
        'content': 'جواب',
        'media_url': null,
        'created_at': '2026-12-07T15:00:00',
        'reply_to': {
          'id': 9,
          'sender_username': 'bob',
          'content': 'سلام',
          'message_type': 'text',
        },
        'read_by_user_ids': [1],
      });
      expect(msg.replyTo, isNotNull);
      expect(msg.replyTo!.id, 9);
      expect(msg.replyTo!.senderUsername, 'bob');
      expect(msg.replyTo!.content, 'سلام');
      expect(msg.readByUserIds, [1]);
      expect(msg.isRead, isTrue);
    });

    test('plain message: no reply, unread (single tick only)', () {
      final msg = ChatMessage.fromJson({
        'id': 11,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'text',
        'content': 'سلام',
        'media_url': null,
        'created_at': '2026-12-07T15:00:00',
        'reply_to': null,
        'read_by_user_ids': [],
      });
      expect(msg.replyTo, isNull);
      expect(msg.readByUserIds, isEmpty);
      expect(msg.isRead, isFalse);
    });

    test('old (pre-v0.2) payloads without the new fields still parse', () {
      final msg = ChatMessage.fromJson({
        'id': 12,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'text',
        'content': 'سلام',
      });
      expect(msg.replyTo, isNull);
      expect(msg.readByUserIds, isEmpty);
      expect(msg.isRead, isFalse);
    });

    test('copyWith adds a reader without touching anything else', () {
      final msg = ChatMessage.fromJson({
        'id': 13,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'text',
        'content': 'سلام',
        'read_by_user_ids': [],
      });
      final read = msg.copyWith(readByUserIds: [1]);
      expect(read.isRead, isTrue);
      expect(read.id, 13);
      expect(read.content, 'سلام');
      expect(msg.isRead, isFalse); // original untouched
    });
  });

  group('ChatMessage v0.3 media fields', () {
    test('image message with media_url parses; caption-less preview is a label', () {
      final msg = ChatMessage.fromJson({
        'id': 20,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'image',
        'content': '',
        'media_url': '/uploads/abc123_photo.jpg',
        'created_at': '2026-12-07T15:00:00',
        'reply_to': null,
        'read_by_user_ids': [],
      });
      expect(msg.messageType, 'image');
      expect(msg.mediaUrl, '/uploads/abc123_photo.jpg');
      expect(msg.previewText, '📷 عکس');
    });

    test('video message preview label', () {
      final msg = ChatMessage.fromJson({
        'id': 21,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'video',
        'content': '',
        'media_url': '/uploads/abc123_clip.mp4',
        'created_at': '2026-12-07T15:00:00',
        'reply_to': null,
        'read_by_user_ids': [],
      });
      expect(msg.messageType, 'video');
      expect(msg.previewText, '🎥 ویدیو');
    });

    test('captioned image preview is the caption, not the label', () {
      final msg = ChatMessage.fromJson({
        'id': 22,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'image',
        'content': 'اینم عکس',
        'media_url': '/uploads/abc123_photo.jpg',
        'created_at': '2026-12-07T15:00:00',
        'reply_to': null,
        'read_by_user_ids': [],
      });
      expect(msg.previewText, 'اینم عکس');
    });

    test('file message keeps the filename as content', () {
      final msg = ChatMessage.fromJson({
        'id': 23,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'file',
        'content': 'report.pdf',
        'media_url': '/uploads/abc123_report.pdf',
        'created_at': '2026-12-07T15:00:00',
        'reply_to': null,
        'read_by_user_ids': [],
      });
      expect(msg.messageType, 'file');
      expect(msg.previewText, 'report.pdf');
    });

    test('text message preview is its content', () {
      final msg = ChatMessage.fromJson({
        'id': 24,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'text',
        'content': 'سلام',
        'media_url': null,
        'created_at': '2026-12-07T15:00:00',
        'reply_to': null,
        'read_by_user_ids': [],
      });
      expect(msg.previewText, 'سلام');
    });
  });

  group('ChatMessage v0.5 file_name', () {
    test('file message parses file_name (the original upload name)', () {
      final msg = ChatMessage.fromJson({
        'id': 30,
        'chat_id': 3,
        'sender_id': 1,
        'sender_username': 'bob',
        'message_type': 'file',
        'content': 'MasihMessenger.apk',
        'media_url': '/uploads/a1b2c3d4e5f6_MasihMessenger.apk',
        'file_name': 'MasihMessenger.apk',
        'created_at': '2026-12-07T20:00:00',
        'reply_to': null,
        'read_by_user_ids': [],
      });
      expect(msg.fileName, 'MasihMessenger.apk');
      expect(msg.mediaUrl, '/uploads/a1b2c3d4e5f6_MasihMessenger.apk');
    });

    test('old (pre-v0.5) payloads without file_name still parse', () {
      final msg = ChatMessage.fromJson({
        'id': 31,
        'chat_id': 3,
        'sender_id': 2,
        'sender_username': 'alice',
        'message_type': 'file',
        'content': 'report.pdf',
        'media_url': '/uploads/a1b2c3d4e5f6_report.pdf',
      });
      expect(msg.fileName, isNull);
      expect(msg.content, 'report.pdf');
    });

    test('copyWith keeps fileName unless overridden', () {
      final msg = ChatMessage.fromJson({
        'id': 32,
        'chat_id': 3,
        'sender_id': 1,
        'sender_username': 'bob',
        'message_type': 'file',
        'content': 'MasihMessenger.apk',
        'media_url': '/uploads/a1b2c3d4e5f6_MasihMessenger.apk',
        'file_name': 'MasihMessenger.apk',
        'read_by_user_ids': [],
      });
      final read = msg.copyWith(readByUserIds: [2]);
      expect(read.fileName, 'MasihMessenger.apk');
      expect(read.isRead, isTrue);
    });
  });

  group('Chat.copyWith (in-place list update, issue 6)', () {
    test('updates last message + time, keeps the rest', () {
      final chat = Chat.fromJson({
        'id': 3,
        'type': 'private',
        'title': null,
        'member_usernames': ['bob', 'alice'],
        'last_message': 'قدیمی',
        'last_message_at': '2026-12-07T14:00:00',
      });
      final updated = chat.copyWith(
        lastMessage: 'جدید',
        lastMessageAt: DateTime.parse('2026-12-07T15:00:00'),
      );
      expect(updated.id, 3);
      expect(updated.lastMessage, 'جدید');
      expect(updated.memberUsernames, ['bob', 'alice']);
      expect(chat.lastMessage, 'قدیمی'); // original untouched
    });
  });
}
