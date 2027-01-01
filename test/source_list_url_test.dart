import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/comic_source_page.dart';

void main() {
  test('jsDelivr address becomes the GitHub address', () {
    expect(
      githubUrlOfJsDelivr(
          'https://cdn.jsdelivr.net/gh/venera-app/venera-configs@main/index.json'),
      'https://raw.githubusercontent.com/venera-app/venera-configs/main/index.json',
    );
  });

  test('other addresses have no GitHub address', () {
    expect(githubUrlOfJsDelivr('https://example.test/index.json'), null);
  });
}