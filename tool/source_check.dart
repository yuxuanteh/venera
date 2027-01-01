// Loads every source of the public list, then reloads them all.
// Run with: flutter run -t tool/source_check.dart
// WARNING: adds all of these sources to the app on the device.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/init.dart';
import 'package:venera/utils/io.dart' show overrideIO;

const base = "https://cdn.jsdelivr.net/gh/venera-app/venera-configs@main/";

Future<void> run() async {
  var dio = Dio(BaseOptions(responseType: ResponseType.plain));
  var list = jsonDecode((await dio.get("${base}index.json")).data) as List;
  var scripts = await Future.wait(list.map((e) async {
    try {
      return (e, (await dio.get("$base${e['fileName']}")).data as String);
    } catch (err) {
      debugPrint("SRC FAIL download ${e['key']}: $err");
      return (e, null);
    }
  }));
  for (var (e, js) in scripts) {
    if (js == null) continue;
    try {
      ComicSourceManager()
          .add(await ComicSourceParser().createAndParse(js, e['fileName']));
    } catch (err) {
      debugPrint("SRC FAIL parse ${e['key']}: ${err.toString().split('\n').first}");
    }
  }
  await Future.delayed(const Duration(seconds: 2));
  var before = ComicSource.all().map((s) => s.key).toSet();
  debugPrint("SRC loaded ${before.length}/${list.length}, rss ${ProcessInfo.currentRss >> 20} MB");
  for (var i = 1; i <= 3; i++) {
    var sw = Stopwatch()..start();
    await ComicSourceManager().reload();
    await Future.delayed(const Duration(seconds: 1));
    var after = ComicSource.all().map((s) => s.key).toSet();
    debugPrint("SRC reload $i: ${after.length} sources, missing ${before.difference(after)}, "
        "${sw.elapsedMilliseconds - 1000} ms, rss ${ProcessInfo.currentRss >> 20} MB");
  }
  var bad = <String>[];
  for (var s in ComicSource.all()) {
    try {
      JsEngine.forSource(s.key).runCode("ComicSource.sources.${s.key}.name");
      s.getSettingsDynamic();
    } catch (e) {
      bad.add("${s.key}: $e");
    }
  }
  debugPrint("SRC engines failing after reload: $bad");
  debugPrint("SRC with login: ${ComicSource.all().where((s) => s.account != null).map((s) => s.key).join(',')}");
  debugPrint("SRC DONE");
}

void main() {
  overrideIO(() async {
    WidgetsFlutterBinding.ensureInitialized();
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Text("source check")))));
    await init();
    await run();
  });
}
