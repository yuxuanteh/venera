import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/utils/data.dart';

void main() {
  test('source data loses its saved account', () {
    var out = jsonDecode(stripLoginFromSourceData(jsonEncode({
      "account": ["me", "secret"],
      "settings": {"domain": "a"},
    })));
    expect(out.containsKey("account"), isFalse);
    expect(out["settings"], {"domain": "a"});
  });

  test('broken source data is not copied', () {
    expect(stripLoginFromSourceData("not json"), "{}");
  });

  test('webdav password is removed, url and user kept', () {
    var out = jsonDecode(stripSecretsFromAppdata(jsonEncode({
      "settings": {
        "webdav": ["https://dav.example", "me", "secret"],
        "theme": 1,
      },
    })));
    expect(out["settings"]["webdav"], ["https://dav.example", "me", ""]);
    expect(out["settings"]["theme"], 1);
  });
}
