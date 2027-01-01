import 'package:cumulus_desktop/storage/ftp_connection.dart';
import 'package:cumulus_desktop/storage/tree_storage_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads MLSD lines', () {
    final file = parseMlsxLine('type=file;size=1234;modify=20260102030405;UNIX.mode=0644; my file; v2.txt')!;
    expect(file.name, 'my file; v2.txt');
    expect(file.size, 1234);
    expect(file.modified, DateTime.utc(2026, 1, 2, 3, 4, 5));
    expect(parseMlsxLine('Type=dir;Modify=20260102030405.123; photos')!.isDirectory, isTrue);
    expect(parseMlsxLine('type=cdir;modify=20260102030405; .'), isNull);
    expect(parseMlsxLine('type=OS.unix=slink:/target;size=3; link')!.isLink, isTrue);
  });

  test('reads Unix LIST lines', () {
    final now = DateTime.utc(2026, 3, 10);
    final file = parseListLine('-rw-r--r--   1 user group   1234 Jan  5 10:20 my  file.txt', now: now)!;
    expect(file.name, 'my  file.txt');
    expect(file.size, 1234);
    expect(file.modified, DateTime.utc(2026, 1, 5, 10, 20));
    // No year and in the future means last year.
    expect(parseListLine('-rw-r--r-- 1 u g 1 Dec 31 23:59 a', now: now)!.modified!.year, 2025);
    expect(parseListLine('drwxr-xr-x 2 u g 4096 Feb  1  2024 dir', now: now)!.isDirectory, isTrue);
    final link = parseListLine('lrwxrwxrwx 1 u g 9 Feb  1  2024 www -> public_html', now: now)!;
    expect(link.name, 'www');
    expect(link.isLink, isTrue);
    expect(parseListLine('-rw-r--r-- 1 owner 77 Feb  1  2024 nogroup', now: now)!.size, 77);
    expect(parseListLine('total 12'), isNull);
  });

  test('reads Windows LIST lines', () {
    final dir = parseListLine('02-03-26  01:05PM       <DIR>          My Folder')!;
    expect(dir.name, 'My Folder');
    expect(dir.isDirectory, isTrue);
    expect(dir.modified, DateTime.utc(2026, 2, 3, 13, 5));
    expect(parseListLine('02-03-2026  12:05AM                 42 a.txt')!.modified, DateTime.utc(2026, 2, 3, 0, 5));
  });

  test('rejects names that could escape the download folder', () {
    for (final name in ['..', '.', '', '../x', r'..\x', 'a/b', 'a\nb']) {
      expect(TreeStorageClient.isSafeName(name), isFalse, reason: name);
    }
    expect(TreeStorageClient.isSafeName('..foo bar.txt'), isTrue);
  });
}
