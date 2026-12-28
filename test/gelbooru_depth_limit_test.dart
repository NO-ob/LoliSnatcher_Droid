import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:lolisnatcher/src/boorus/booru_type.dart';
import 'package:lolisnatcher/src/boorus/gelbooru_handler.dart';
import 'package:lolisnatcher/src/data/booru.dart';
import 'package:lolisnatcher/src/handlers/settings_handler.dart';
import 'package:lolisnatcher/src/handlers/tag_handler.dart';

const int perPage = 20;
const int totalPosts = 2500;

// Imitates gelbooru api: newest posts first (or oldest with sort:id:asc), plain text response after 1000 posts
Future<void> respond(HttpRequest request) async {
  final query = request.uri.queryParameters;
  final response = request.response;
  final int offset = int.parse(query['pid']!) * perPage;
  final String tags = query['tags']!;
  final int before = int.parse(RegExp(r'id:<(\d+)').firstMatch(tags)?.group(1) ?? '${totalPosts + 1}');
  final int after = int.parse(RegExp(r'id:>(\d+)').firstMatch(tags)?.group(1) ?? '0');
  final List<int> ids = [for (int id = before - 1; id > after; id--) id];
  final sortedIds = tags.contains('sort:id:asc') ? ids.reversed : ids;
  if (offset > 1000) {
    response.headers.contentType = ContentType.html;
    response.write('Too deep! Pull it back some.');
  } else {
    response.headers.contentType = ContentType.json;
    response.write(
      jsonEncode({
        '@attributes': {'count': ids.length},
        'post': [
          for (final id in sortedIds.skip(offset).take(perPage))
            {'id': id, 'file_url': 'http://localhost/$id.jpg', 'preview_url': '', 'tags': '', 'owner': ''},
        ],
      }),
    );
  }
  await response.close();
}

Future<void> main() async {
  final SettingsHandler settingsHandler = SettingsHandler.register();
  await settingsHandler.initialize();
  settingsHandler.tagTypeFetchEnabled = false;
  await TagHandler.register().initialize();

  late HttpServer server;
  late GelbooruHandler handler;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(respond);
    handler = GelbooruHandler(Booru('test', BooruType.Gelbooru, '', 'http://127.0.0.1:${server.port}', ''), perPage);
  });

  tearDown(() => server.close(force: true));

  Future<void> loadAll(String tags) async {
    while (!handler.locked && handler.errorString.isEmpty) {
      handler.pageNum++;
      await handler.search(tags, null);
    }
  }

  for (final tags in ['', 'test sort:id', 'test sort:id:desc', 'sort:id:asc test']) {
    test('"$tags" loads every post past the limit without gaps or duplicates', () async {
      await loadAll(tags);
      expect(handler.errorString, isEmpty);
      final newestFirst = [for (int id = totalPosts; id > 0; id--) '$id'];
      expect(
        handler.fetched.map((e) => e.serverId),
        tags.contains('asc') ? newestFirst.reversed : newestFirst,
      );
      expect(handler.totalCount.value, totalPosts);

      // new search in the same handler starts from the newest post again
      handler.pageNum = 0;
      await handler.search('other', null);
      expect(handler.fetched.first.serverId, '$totalPosts');
    });
  }

  for (final tags in ['sort:score', 'test sort:score:asc', 'Sort:Random test']) {
    test('"$tags" stops with a readable error', () async {
      await loadAll(tags);
      expect(handler.errorString, contains('current sorting'));
    });
  }

  test('starting past the limit shows a readable error', () async {
    handler.pageNum = 99;
    await loadAll('test');
    expect(handler.errorString, contains('earlier page'));
  });
}
