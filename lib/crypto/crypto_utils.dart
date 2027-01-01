import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Port of the original extension's crypto-utils.js.
///
/// Packaging format (identical to the JS implementation): base64(salt(16) || iv(12) || ciphertext+tag).
/// PBKDF2-HMAC-SHA256, 100,000 iterations, 256-bit AES-GCM key.
class CryptoUtils {
  CryptoUtils._();

  static const _pbkdf2Iterations = 100000;
  static const _saltLength = 16;
  static const _ivLength = 12;

  static final _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _pbkdf2Iterations,
    bits: 256,
  );
  static final _aesGcm = AesGcm.with256bits();
  static final _secureRandom = Random.secure();

  static Uint8List _randomBytes(int length) {
    return Uint8List.fromList(List<int>.generate(length, (_) => _secureRandom.nextInt(256)));
  }

  static Future<SecretKey> _deriveKey(String password, List<int> salt) {
    return _pbkdf2.deriveKeyFromPassword(password: password, nonce: salt);
  }

  static Future<String> encryptData(String plaintext, String password) async {
    final salt = _randomBytes(_saltLength);
    final nonce = _randomBytes(_ivLength);
    final secretKey = await _deriveKey(password, salt);

    final secretBox = await _aesGcm.encrypt(
      utf8.encode(plaintext),
      secretKey: secretKey,
      nonce: nonce,
    );

    final result = BytesBuilder();
    result.add(salt);
    result.add(nonce);
    result.add(secretBox.cipherText);
    result.add(secretBox.mac.bytes);
    return base64Encode(result.toBytes());
  }

  static Future<String> decryptData(String ciphertextB64, String password) async {
    final data = base64Decode(ciphertextB64);
    if (data.length < _saltLength + _ivLength + 16) {
      throw const FormatException('Ciphertext too short');
    }
    final salt = data.sublist(0, _saltLength);
    final nonce = data.sublist(_saltLength, _saltLength + _ivLength);
    final rest = data.sublist(_saltLength + _ivLength);
    final macBytes = rest.sublist(rest.length - 16);
    final cipherText = rest.sublist(0, rest.length - 16);

    final secretKey = await _deriveKey(password, salt);
    final secretBox = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));

    final decrypted = await _aesGcm.decrypt(secretBox, secretKey: secretKey);
    return utf8.decode(decrypted);
  }
}
