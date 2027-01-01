// Searches, opens and reads one comic from every source of the public list.
// Run with: flutter run -t tool/read_check.dart
// WARNING: adds all of these sources to the app on the device.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/init.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/io.dart' show overrideIO;

const keywords = ["love", "恋", "the"];

/// Source keys to test, comma separated; all if empty.
/// Set with --dart-define=ONLY=key1,key2
const only = String.fromEnvironment("ONLY");

String short(Object? e) {
  var s = "$e".replaceAll(RegExp(r'\s+'), ' ');
  return s.length > 160 ? s.substring(0, 160) : s;
}

Future<T> step<T>(Future<Res<T>> Function() f) async {
  var r = await f().timeout(const Duration(seconds: 30));
  if (r.error) throw r.errorMessage ?? "error";
  return r.data;
}

Future<List<Comic>> search(ComicSource s) async {
  var p = s.searchPageData;
  if (p == null || (p.loadPage == null && p.loadNext == null)) {
    return [];
  }
  var options = (p.searchOptions ?? []).map((e) => e.defaultValue).toList();
  for (var k in keywords) {
    var r = await step(() => p.loadPage != null
        ? p.loadPage!(k, 1, options)
        : p.loadNext!(k, null, options));
    if (r.isNotEmpty) return r;
  }
  throw "no results for $keywords";
}

Future<List<Comic>> explore(ComicSource s) async {
  for (var p in s.explorePages) {
    List<Object> r = [];
    if (p.loadPage != null) {
      r = await step(() => p.loadPage!(1));
    } else if (p.loadNext != null) {
      r = await step(() => p.loadNext!(null));
    } else if (p.loadMultiPart != null) {
      r = await step(p.loadMultiPart!);
    } else if (p.loadMixed != null) {
      r = await step(() => p.loadMixed!(1));
    }
    var comics = [
      for (var e in r)
        if (e is Comic)
          e
        else if (e is ExplorePagePart)
          ...e.comics
        else if (e is List)
          ...e.whereType<Comic>()
    ];
    if (comics.isNotEmpty) return comics;
  }
  throw "no comics on the explore pages";
}

Future<String> read(ComicSource s, Comic c) async {
  var d = await step(() => s.loadComicInfo!(c.id));
  var chapters = d.chapters?.allChapters.keys.toList() ?? [];
  // Later chapters are often paid, so read the first one.
  var ep = chapters.firstOrNull;
  var pages = await step(() => s.loadComicPages!(c.id, ep));
  if (pages.isEmpty) throw "chapter has no pages";
  Uint8List? image;
  await for (var p in ImageDownloader.loadComicImageUnwrapped(
          pages.first, s.key, c.id, ep ?? "0")
      .timeout(const Duration(seconds: 30))) {
    image = p.imageBytes ?? image;
  }
  if (image == null) throw "no image data";
  var frame = await (await ui.instantiateImageCodec(image)).getNextFrame();
  return "${chapters.length} chapters, ${pages.length} pages, "
      "image ${frame.image.width}x${frame.image.height}";
}

Future<void> testSource(ComicSource s) async {
  var out = <String>[];
  List<Comic> comics = [];
  try {
    comics = await search(s);
    out.add(comics.isEmpty ? "search NONE" : "search OK(${comics.length})");
  } catch (e) {
    out.add("search FAIL: ${short(e)}");
  }
  if (comics.isEmpty) {
    try {
      comics = await explore(s);
      out.add("explore OK(${comics.length})");
    } catch (e) {
      out.add("explore FAIL: ${short(e)}");
    }
  }
  // One comic can be deleted or paid, so try up to eight.
  Object? error;
  String? result;
  for (var c in comics.take(8)) {
    try {
      result = await read(s, c);
      break;
    } catch (e) {
      error = e;
    }
  }
  if (comics.isNotEmpty) {
    out.add(result != null ? "read OK: $result" : "read FAIL: ${short(error)}");
  }
  debugPrint("READ ${s.key} | login=${s.account != null} | ${out.join(' | ')}");
}

Future<void> run() async {
  var url = appdata.settings['comicSourceListUrl'] as String;
  var base = url.substring(0, url.lastIndexOf('/') + 1);
  // AppDio, because that is what the app's own source list page uses.
  var dio = AppDio(BaseOptions(responseType: ResponseType.plain));
  var list = jsonDecode((await dio.get(url)).data) as List;
  debugPrint("READ list ${list.length}");
  await Future.wait(list.map((e) async {
    try {
      var js = (await dio.get("$base${e['fileName']}")).data as String;
      ComicSourceManager()
          .add(await ComicSourceParser().createAndParse(js, e['fileName']));
    } catch (err) {
      debugPrint("READ ${e['key']} | LOAD FAIL: ${short(err)}");
    }
  }));
  await Future.delayed(const Duration(seconds: 3));
  var queue = ComicSource.all()
      .where((s) => only.isEmpty || only.split(",").contains(s.key))
      .toList();
  debugPrint("READ loaded ${queue.length}");
  await Future.wait(List.generate(5, (_) async {
    while (queue.isNotEmpty) {
      var s = queue.removeLast();
      try {
        await testSource(s).timeout(const Duration(seconds: 150));
      } catch (e) {
        debugPrint("READ ${s.key} | TIMEOUT/CRASH: ${short(e)}");
      }
    }
  }));
  debugPrint("READ DONE");
}

void main() {
  overrideIO(() async {
    WidgetsFlutterBinding.ensureInitialized();
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Text("read check")))));
    await init();
    try {
      await run();
    } catch (e, s) {
      debugPrint("READ FATAL ${short(e)}\n$s");
    }
  });
}
