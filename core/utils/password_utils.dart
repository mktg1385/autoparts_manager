import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// ساخت نمک تصادفی برای هش رمز
String newSalt() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return base64UrlEncode(bytes);
}

/// هش رمز با نمک و چند دور SHA-256. رمز خام هرگز ذخیره نمی‌شود.
String hashPassword(String password, String salt, {int rounds = 3000}) {
  final data = utf8.encode('$salt:$password');
  var digest = sha256.convert(data);
  for (var i = 0; i < rounds; i++) {
    digest = sha256.convert([...digest.bytes, ...data]);
  }
  return digest.toString();
}