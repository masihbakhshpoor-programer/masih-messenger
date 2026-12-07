import 'package:flutter_test/flutter_test.dart';
import 'package:masih_messenger/utils/file_names.dart';

void main() {
  group('sanitizeFileName', () {
    test('plain name passes through', () {
      expect(sanitizeFileName('MasihMessenger.apk'), 'MasihMessenger.apk');
    });

    test('path separators are stripped — only the last segment survives', () {
      expect(sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(sanitizeFileName('/tmp/evil.apk'), 'evil.apk');
      expect(sanitizeFileName('a\\b\\c.apk'), 'c.apk');
    });

    test('empty / dot-only names fall back to "file"', () {
      expect(sanitizeFileName(''), 'file');
      expect(sanitizeFileName('..'), 'file');
      expect(sanitizeFileName('.'), 'file');
      expect(sanitizeFileName('/'), 'file');
    });
  });

  group('stripUuidPrefix', () {
    test('12-hex uuid prefix is stripped', () {
      expect(
        stripUuidPrefix('a1b2c3d4e5f6_MasihMessenger.apk'),
        'MasihMessenger.apk',
      );
    });

    test('names without the prefix pass through unchanged', () {
      expect(stripUuidPrefix('MasihMessenger.apk'), 'MasihMessenger.apk');
      // 11 hex chars is not the prefix; 13 is not either.
      expect(stripUuidPrefix('a1b2c3d4e5f_MasihMessenger.apk'),
          'a1b2c3d4e5f_MasihMessenger.apk');
      expect(stripUuidPrefix('a1b2c3d4e5f6a7_MasihMessenger.apk'),
          'a1b2c3d4e5f6a7_MasihMessenger.apk');
      // Uppercase hex is not the server's prefix format.
      expect(stripUuidPrefix('A1B2C3D4E5F6_MasihMessenger.apk'),
          'A1B2C3D4E5F6_MasihMessenger.apk');
    });
  });

  group('deriveDownloadName (v0.5 priority order)', () {
    test('file_name wins over everything', () {
      expect(
        deriveDownloadName(
          fileName: 'MasihMessenger.apk',
          content: 'other.apk',
          messageType: 'file',
          mediaUrl: '/uploads/a1b2c3d4e5f6_stored.apk',
        ),
        'MasihMessenger.apk',
      );
    });

    test('pre-v0.5 file message: content (the filename) is used', () {
      expect(
        deriveDownloadName(
          content: 'report.pdf',
          messageType: 'file',
          mediaUrl: '/uploads/a1b2c3d4e5f6_report.pdf',
        ),
        'report.pdf',
      );
    });

    test('image/video without file_name: stored basename, uuid stripped', () {
      expect(
        deriveDownloadName(
          content: '',
          messageType: 'image',
          mediaUrl: '/uploads/a1b2c3d4e5f6_photo.jpg',
        ),
        'photo.jpg',
      );
    });

    test('content is NOT used for non-file messages (it is a caption)', () {
      expect(
        deriveDownloadName(
          content: 'عکس قشنگ',
          messageType: 'image',
          mediaUrl: '/uploads/a1b2c3d4e5f6_photo.jpg',
        ),
        'photo.jpg',
      );
    });

    test('hostile file_name is sanitized, never a path', () {
      expect(
        deriveDownloadName(fileName: '../../evil.apk'),
        'evil.apk',
      );
      expect(
        deriveDownloadName(fileName: ''),
        'file',
      );
    });

    test('nothing at all falls back to "file"', () {
      expect(deriveDownloadName(), 'file');
    });
  });

  group('isApkName', () {
    test('matches .apk case-insensitively', () {
      expect(isApkName('MasihMessenger.apk'), isTrue);
      expect(isApkName('app.APK'), isTrue);
      expect(isApkName('photo.jpg'), isFalse);
      expect(isApkName('apk'), isFalse);
    });
  });
}
