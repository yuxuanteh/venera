import 'package:flutter_test/flutter_test.dart';
import 'package:venera/network/app_dio.dart';

void main() {
  test('login fields in JSON are hidden, others kept', () {
    var out = redactSecrets(
        r'{"token":"a\"b","user_password": "c","expires":5,"author":"Bob","accessToken":12}');
    expect(out,
        '{"token":"********","user_password": "********","expires":5,"author":"Bob","accessToken":"********"}');
  });

  test('a value cut off by the log limit is still hidden', () {
    expect(redactSecrets('{"token":"abc...'), '{"token":"********"');
  });

  test('login fields in a URL are hidden', () {
    expect(redactSecrets('https://a.test/x?page=1&auth_token=abc&q=z'),
        'https://a.test/x?page=1&auth_token=********&q=z');
  });

  test('login headers are hidden', () {
    expect(
      redactHeaders({
        'Cookie': 'a=b',
        'set-cookie': 'a=b',
        'Authorization': 'Bearer x',
        'User-Agent': 'ua',
      }),
      {
        'Cookie': '********',
        'set-cookie': '********',
        'Authorization': '********',
        'User-Agent': 'ua',
      },
    );
  });
}