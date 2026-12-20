import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:turboshare/server/sanitize.dart';

void main() {
  group('sanitizeFileName', () {
    test('keeps ordinary names', () {
      expect(sanitizeFileName('photo.jpg'), 'photo.jpg');
      expect(
        sanitizeFileName('My Report (final).pdf'),
        'My Report (final).pdf',
      );
      expect(sanitizeFileName('archive.tar.gz'), 'archive.tar.gz');
      expect(sanitizeFileName('Résumé – 日本語.docx'), 'Résumé – 日本語.docx');
    });

    test('drops directories and traversal', () {
      expect(sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(sanitizeFileName(r'..\..\Windows\win.ini'), 'win.ini');
      expect(sanitizeFileName('C:/x/y.txt'), 'y.txt');
      expect(sanitizeFileName('..'), 'file');
      expect(sanitizeFileName('.'), 'file');
      expect(sanitizeFileName('/'), 'file');
    });

    test('removes forbidden and control characters', () {
      expect(sanitizeFileName('a<b>c:d"e|f?g*h.txt'), 'a_b_c_d_e_f_g_h.txt');
      expect(sanitizeFileName('bad\u0000name\n.txt'), 'bad_name_.txt');
    });

    test('removes invisible direction overrides', () {
      final spoof = 'photo${String.fromCharCode(0x202E)}gpj.exe';
      expect(sanitizeFileName(spoof), 'photogpj.exe');
      final zw = 'a${String.fromCharCode(0x200B)}b.txt';
      expect(sanitizeFileName(zw), 'ab.txt');
    });

    test('drops lone surrogates', () {
      final s = 'x${String.fromCharCode(0xD800)}y.txt';
      expect(sanitizeFileName(s), 'xy.txt');
    });

    test('no hidden files, trailing dots or spaces', () {
      expect(sanitizeFileName('.bashrc'), 'bashrc');
      expect(sanitizeFileName('name. . .'), 'name');
      expect(sanitizeFileName('  spaced.txt  '), 'spaced.txt');
    });

    test('escapes Windows reserved names', () {
      expect(sanitizeFileName('CON'), '_CON');
      expect(sanitizeFileName('con.txt'), '_con.txt');
      expect(sanitizeFileName('NUL.tar.gz'), '_NUL.tar.gz');
      expect(sanitizeFileName('com1.log'), '_com1.log');
      expect(sanitizeFileName('LPT9'), '_LPT9');
      expect(sanitizeFileName('console.txt'), 'console.txt');
    });

    test('limits length in UTF-8 bytes and keeps the extension', () {
      final long = '${'é' * 300}.jpeg';
      final out = sanitizeFileName(long, maxBytes: 180);
      expect(utf8.encode(out).length, lessThanOrEqualTo(180));
      expect(out.endsWith('.jpeg'), isTrue);
      final emoji = '${'😀' * 100}.png';
      final out2 = sanitizeFileName(emoji, maxBytes: 50);
      expect(utf8.encode(out2).length, lessThanOrEqualTo(50));
      expect(out2.endsWith('.png'), isTrue);
      expect(out2.runes.where((r) => r == 0xFFFD), isEmpty);
    });

    test('empty becomes file', () {
      expect(sanitizeFileName(''), 'file');
      expect(sanitizeFileName('   '), 'file');
      expect(sanitizeFileName('***'), '___');
    });
  });

  test('numberedFileName', () {
    expect(numberedFileName('a.txt', 1), 'a (1).txt');
    expect(numberedFileName('a', 2), 'a (2)');
    expect(numberedFileName('a.tar.gz', 3), 'a.tar (3).gz');
  });

  test('describeUserAgent', () {
    expect(
      describeUserAgent(
        'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36',
      ),
      'Chrome on Android',
    );
    expect(
      describeUserAgent(
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) '
        'Gecko/20100101 Firefox/133.0',
      ),
      'Firefox on Windows',
    );
    expect(describeUserAgent(null), 'Unknown device');
  });
}
