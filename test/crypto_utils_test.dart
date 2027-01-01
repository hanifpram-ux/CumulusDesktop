import 'package:cumulus_desktop/crypto/crypto_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CryptoUtils', () {
    test('round-trips plaintext with the correct password', () async {
      const plaintext = '{"servers":[{"name":"My R2 Bucket"}]}';
      const password = 'correct horse battery staple';

      final encrypted = await CryptoUtils.encryptData(plaintext, password);
      final decrypted = await CryptoUtils.decryptData(encrypted, password);

      expect(decrypted, plaintext);
    });

    test('produces a different blob (fresh salt/iv) on each encryption', () async {
      const plaintext = 'same input';
      const password = 'pw';

      final a = await CryptoUtils.encryptData(plaintext, password);
      final b = await CryptoUtils.encryptData(plaintext, password);

      expect(a, isNot(equals(b)));
    });

    test('throws when decrypting with the wrong password', () async {
      const plaintext = 'top secret';
      final encrypted = await CryptoUtils.encryptData(plaintext, 'right-password');

      expect(
        () => CryptoUtils.decryptData(encrypted, 'wrong-password'),
        throwsA(anything),
      );
    });
  });
}
