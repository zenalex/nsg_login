import 'package:flutter_test/flutter_test.dart';
import 'package:nsg_login/social_login/social_login_exception.dart';

void main() {
  bool expected(int code) => NsgSocialLoginException(
    message: 'text',
    method: 'PhoneLoginVerifyVK',
    code: code,
  ).isExpected;

  test('отказ сервера и обрыв связи ожидаемы', () {
    expect(expected(403), isTrue);
    expect(expected(0), isTrue);
  });

  // nsg_data отдаёт таймаут соединения, отправки и ответа кодом 2.
  test('таймаут связи ожидаем', () {
    expect(expected(2), isTrue);
  });

  test('сбой сервера и код провайдера остаются дефектом', () {
    for (final code in [1, 5, 404, 500, 502, 40303]) {
      expect(expected(code), isFalse, reason: 'code $code');
    }
  });
}
