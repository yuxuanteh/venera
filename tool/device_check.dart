// Device check, run with: flutter run -t tool/device_check.dart
// WARNING: overwrites this app's sources, cookies and settings on the device.
// All accounts here are dummies served by an HTTP server inside the app.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/init.dart';
import 'package:venera/network/cookie_jar.dart';
import 'package:venera/utils/data.dart';
import 'package:venera/utils/io.dart' show overrideIO;
import 'package:zip_flutter/zip_flutter.dart';

int passed = 0, failed = 0;

void check(String name, bool ok, [Object? detail]) {
  ok ? passed++ : failed++;
  debugPrint("CHECK ${ok ? 'PASS' : 'FAIL'} $name${ok ? '' : ' :: $detail'}");
}

Future<void> section(String name, Future<void> Function() body) async {
  try {
    await body();
  } catch (e, s) {
    check("$name (exception)", false, "$e\n$s");
  }
}

String sourceJs(String cls, String key, int port) => '''
class $cls extends ComicSource {
  name = "$cls"
  key = "$key"
  version = "1.0.0"
  minAppVersion = "1.0.0"
  url = ""
  init() { this.saveData("inited", true) }
  account = {
    login: async (account, pwd) => {
      let res = await Network.post("http://127.0.0.1:$port/login", {"Content-Type": "application/json"}, JSON.stringify({account: account, pwd: pwd}))
      if (res.status !== 200) throw "Invalid login"
      this.saveData("token", JSON.parse(res.body).token)
      return "ok"
    },
    logout: () => { this.deleteData("token") },
    registerWebsite: null
  }
  settings = { domain: { title: "Domain", type: "input", default: "default.test" } }
  search = {
    load: async (keyword, options, page) => {
      let res = await Network.get("http://127.0.0.1:$port/" + (keyword === "slow" ? "slow" : "me"), {})
      if (res.status !== 200) throw "Login expired"
      return { comics: [new Comic({id: "1", title: JSON.parse(res.body).user + ":" + keyword, cover: ""})], maxPage: 1 }
    },
    optionList: []
  }
  comic = { loadInfo: async (id) => { throw "unused" }, loadEp: async (id, ep) => ({images: []}) }
}
''';

Directory get srcDir => Directory("${App.dataPath}/comic_source");
File dataFile(String key) => File("${srcDir.path}/$key.data");
Map readData(String key) => jsonDecode(dataFile(key).readAsStringSync());
Future<void> settle() => Future.delayed(const Duration(milliseconds: 600));

Future<Directory> unzip(File f) async {
  var d = Directory("${App.cachePath}/check_unzip");
  if (d.existsSync()) d.deleteSync(recursive: true);
  d.createSync();
  // In a short-lived isolate, like the app does: openAndExtract frees a buffer
  // twice, the second time when its isolate runs finalizers.
  var zip = f.path, out = d.path;
  await Isolate.run(() => ZipFile.openAndExtract(zip, out));
  return d;
}

bool contains(Directory d, String secret) => d
    .listSync(recursive: true)
    .whereType<File>()
    .any((f) => latin1.decode(f.readAsBytesSync()).contains(secret));

Future<String> search(String key) async {
  var r = await ComicSource.find(key)!.searchPageData!.loadPage!("kw", 1, []);
  return r.error ? "ERR ${r.errorMessage}" : r.data.first.title;
}

Future<void> run() async {
  var server = await HttpServer.bind("127.0.0.1", 0);
  server.listen((req) async {
    if (req.uri.path == "/login") {
      var b = jsonDecode(await utf8.decodeStream(req));
      if (b["pwd"] == "pw-${b["account"]}-not-real") {
        req.response.headers
            .add("set-cookie", "session=cookie-${b["account"]}; Path=/");
        req.response.write(jsonEncode({"token": "token-${b["account"]}"}));
      } else {
        req.response.statusCode = 401;
      }
    } else {
      if (req.uri.path == "/slow") {
        await Future.delayed(const Duration(milliseconds: 1500));
      }
      var c = req.cookies.where((c) => c.name == "session").firstOrNull?.value;
      if (c == null) {
        req.response.statusCode = 401;
      } else {
        req.response.write(jsonEncode({"user": c}));
      }
    }
    await req.response.close();
  });
  var port = server.port;

  await section("export before any settings are saved", () async {
    var f = File("${App.dataPath}/appdata.json");
    debugPrint("CHECK INFO appdata.json exists at first start: ${f.existsSync()}");
    var out = await exportAppData(false);
    check("fresh export works", out.existsSync() && out.lengthSync() > 0);
  });

  for (var s in ComicSource.all()) {
    ComicSourceManager().remove(s.key);
  }
  if (srcDir.existsSync()) srcDir.deleteSync(recursive: true);
  srcDir.createSync();
  SingleInstanceCookieJar.instance!.deleteAll();
  appdata.settings['webdav'] = [];
  appdata.settings['backupIncludeLogins'] = false;

  await section("load", () async {
    for (var (c, k) in [("SourceA", "check_a"), ("SourceB", "check_b")]) {
      ComicSourceManager()
          .add(await ComicSourceParser().createAndParse(sourceJs(c, k, port), "$k.js"));
    }
    await settle();
    check("two sources loaded", ComicSource.all().length == 2);
    check("separate engines",
        !identical(JsEngine.forSource("check_a"), JsEngine.forSource("check_b")));
    check("init() ran", ComicSource.find("check_a")!.data["inited"] == true);
    check("setting default readable",
        JsEngine.forSource("check_a").runCode("ComicSource.sources.check_a.loadSetting('domain')") == "default.test");
  });

  await section("login", () async {
    var a = ComicSource.find("check_a")!, b = ComicSource.find("check_b")!;
    var bad = await a.account!.login!("alice", "wrong");
    check("wrong password rejected", bad.error && !a.isLogged);
    var ok = await a.account!.login!("alice", "pw-alice-not-real");
    check("login A", !ok.error && a.isLogged, ok.errorMessage);
    check("B still logged out", !b.isLogged);
    check("request after login", await search("check_a") == "cookie-alice:kw", await search("check_a"));
    check("re-login", await a.reLogin());
    await settle();
    check("A token saved", readData("check_a")["token"] == "token-alice");
  });

  await section("isolation", () async {
    var e = JsEngine.forSource("check_b");
    check("B cannot see A object", e.runCode("ComicSource.sources.check_a === undefined") == true);
    var stolen = e.runCode("sendMessage({method:'load_data', key:'check_a', data_key:'token'})");
    check("B cannot read A data", stolen == null, stolen);
    e.runCode("sendMessage({method:'save_data', key:'check_a', data_key:'token', data:'hacked'})");
    check("B cannot write A data", ComicSource.find("check_a")!.data["token"] == "token-alice");
    e.runCode("sendMessage({method:'delete_data', key:'check_a', data_key:'token'})");
    check("B isLogged uses own key", e.runCode("sendMessage({method:'isLogged', key:'check_a'})") == false);
  });

  await section("close with a running request", () async {
    var slow = ComicSource.find("check_b")!.searchPageData!.loadPage!("slow", 1, []);
    await Future.delayed(const Duration(milliseconds: 200));
    await ComicSourceManager().reload();
    var r = await slow.timeout(const Duration(seconds: 5));
    check("running request ends with an error", r.error);
    await Future.delayed(const Duration(seconds: 2));
    check("app alive after late response", ComicSource.all().length == 2);
  });

  await section("remove and re-add a source", () async {
    var b = ComicSource.find("check_b")!;
    var js = File(b.filePath).readAsStringSync();
    ComicSourceManager().remove("check_b");
    check("A works after removing B", await search("check_a") == "cookie-alice:kw");
    ComicSourceManager().add(await ComicSourceParser().parse(js, b.filePath));
    check("B loaded again", ComicSource.find("check_b") != null);
  });

  await section("reload", () async {
    await ComicSourceManager().reload();
    await settle();
    check("still logged in after reload", ComicSource.find("check_a")!.isLogged);
    check("request after reload", await search("check_a") == "cookie-alice:kw");
  });

  // What the app itself stores after a web-page login, plus a user setting.
  var a0 = ComicSource.find("check_a")!;
  a0.data["_localStorage"] = {"auth": "ls-alice-secret"};
  a0.data["settings"] = {"domain": "mine.test"};
  await a0.saveData();
  appdata.settings['webdav'] = ["http://127.0.0.1:1/dav", "davuser", "davpass-not-real"];
  await appdata.saveData(false);
  await settle();
  const secrets = {
    "cookie": "cookie-alice",
    "password": "pw-alice-not-real",
    "source token": "token-alice",
    "localStorage": "ls-alice-secret",
    "webdav password": "davpass-not-real",
  };

  late File offBackup, onBackup;
  await section("export", () async {
    var f = await exportAppData(false);
    offBackup = f.copySync("${App.cachePath}/check_off.venera");
    var d = await unzip(offBackup);
    for (var s in secrets.entries) {
      check("OFF: no ${s.key}", !contains(d, s.value), "found in backup");
    }
    check("OFF: no cookie.db", !File("${d.path}/cookie.db").existsSync());
    check("OFF: source setting kept", contains(d, "mine.test"));
    check("OFF: source code kept", File("${d.path}/comic_source/check_a.js").existsSync());
    appdata.settings['backupIncludeLogins'] = true;
    f = await exportAppData(false);
    onBackup = f.copySync("${App.cachePath}/check_on.venera");
    d = await unzip(onBackup);
    for (var s in secrets.entries) {
      check("ON: has ${s.key}", contains(d, s.value));
    }
  });

  await section("import OFF backup, same device", () async {
    appdata.settings['backupIncludeLogins'] = false;
    await importAppData(offBackup);
    await settle();
    var a = ComicSource.find("check_a")!;
    check("local login kept", a.data["account"] is List && a.data["account"][0] == "alice", a.data);
    check("local token kept", a.data["token"] == "token-alice", a.data);
    check("local localStorage kept", a.data["_localStorage"]?["auth"] == "ls-alice-secret", a.data);
    check("local cookies kept", await search("check_a") == "cookie-alice:kw");
    check("webdav password kept", appdata.settings['webdav'][2] == "davpass-not-real");
  });

  Future<void> wipe() async {
    await settle();
    for (var s in ComicSource.all()) {
      ComicSourceManager().remove(s.key);
    }
    srcDir.deleteSync(recursive: true);
    srcDir.createSync();
    SingleInstanceCookieJar.instance!.deleteAll();
  }

  await section("import backup that has the source but no data for it", () async {
    var d = await unzip(offBackup);
    File("${d.path}/comic_source/check_a.data").deleteSync();
    File("${srcDir.path}/orphan.data").writeAsStringSync('{"account":["x","y"]}');
    var path = "${App.cachePath}/check_nodata.venera";
    if (File(path).existsSync()) File(path).deleteSync();
    var z = ZipFile.open(path);
    for (var f in d.listSync(recursive: true).whereType<File>()) {
      z.addFile(f.path.substring(d.path.length + 1), f.path);
    }
    z.close();
    await importAppData(File(path));
    await settle();
    check("login kept without backup data", ComicSource.find("check_a")!.isLogged);
    check("orphan data removed", !dataFile("orphan").existsSync());
  });

  await section("import OFF backup, new device", () async {
    await wipe();
    await importAppData(offBackup);
    await settle();
    var a = ComicSource.find("check_a")!;
    check("new device: sources restored", ComicSource.all().length == 2);
    check("new device: logged out", !a.isLogged && a.data["token"] == null, a.data);
    check("new device: setting restored", a.data["settings"]?["domain"] == "mine.test");
    check("new device: request needs login", (await search("check_a")).startsWith("ERR"));
    check("new device: can log in", !(await a.account!.login!("alice", "pw-alice-not-real")).error);
  });

  await section("import ON backup, new device", () async {
    await wipe();
    await importAppData(onBackup);
    await settle();
    var a = ComicSource.find("check_a")!;
    check("ON restore: logged in", a.isLogged && a.data["token"] == "token-alice", a.data);
    check("ON restore: cookies work", await search("check_a") == "cookie-alice:kw", await search("check_a"));
    check("ON restore: switch not synced", appdata.settings['backupIncludeLogins'] == false);
  });

  var logText = Log.logs.map((l) => l.content).join("\n");
  check("log has requests", logText.contains("/login"));
  for (var s in ["pw-alice-not-real", "token-alice", "session=cookie-alice"]) {
    check("log does not contain $s", !logText.contains(s));
  }

  await server.close(force: true);
  for (var l in Log.logs.where((l) => l.level == LogLevel.error)) {
    debugPrint("CHECK LOG ${l.title}: ${l.content.split('\n').take(3).join(' | ')}");
  }
  debugPrint("CHECK DONE passed=$passed failed=$failed");
}

void main() {
  overrideIO(() async {
    WidgetsFlutterBinding.ensureInitialized();
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Text("device check")))));
    await init();
    await run();
  });
}
