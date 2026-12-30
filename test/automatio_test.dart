import 'dart:convert';

import 'package:automatio/automatio.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// Gives prepared answers, one per request, and keeps what it was sent. A null
/// answer is a lost connection.
class FakeApi {
  FakeApi(this.answers);

  final List<http.Response?> answers;
  final requests = <http.Request>[];
  final pauses = <int>[];

  late final client = Automatio(
    'aut_test_FAKE_key',
    client: MockClient((request) async {
      requests.add(request);
      return answers.removeAt(0) ?? (throw http.ClientException('lost'));
    }),
    sleep: (time) async => pauses.add(time.inSeconds),
  );

  Map<String, Object?> body(int index) =>
      jsonDecode(requests[index].body) as Map<String, Object?>;
}

http.Response answer(
  int status,
  Object body, [
  Map<String, String> headers = const {},
]) => http.Response.bytes(
  utf8.encode(body is String ? body : jsonEncode(body)),
  status,
  headers: headers,
);

Matcher refusal(Object message, [Object? status = anything]) => throwsA(
  isA<AutomatioException>()
      .having((error) => error.message, 'message', message)
      .having((error) => error.status, 'status', status),
);

const noResults = {
  'success': true,
  'data': {'results': <Object>[]},
};

void main() {
  test('a task is started and waited for', () async {
    final api = FakeApi([
      answer(202, {'jobId': 'job/1'}),
      answer(200, {'status': 'running'}),
      answer(200, {
        'status': 'completed',
        'result': 'Three makers',
        'creditsSpent': 12,
      }),
    ]);
    final task = await api.client.runTask('Find them', model: 'm');
    expect(
      [task.id, task.status, task.result, task.creditsSpent],
      ['job/1', 'completed', 'Three makers', 12],
    );
    expect(api.pauses, [4]);
    expect(
      [
        for (final request in api.requests)
          '${request.method} ${request.url}'.replaceFirst(
            'https://automatio.ai/api/v1',
            '',
          ),
      ],
      ['POST /agent', 'GET /agent/job%2F1', 'GET /agent/job%2F1'],
    );
    expect(
      api.requests[0].headers['authorization'],
      'Bearer aut_test_FAKE_key',
    );
    expect(api.body(0), {
      'goal': 'Find them',
      'model': 'm',
      'idempotencyKey': matches(r'^dart-[0-9a-f]{32}$'),
    });
  });

  test('a long task comes back running', () async {
    final api = FakeApi([
      answer(202, {'jobId': 'job'}),
      for (var i = 0; i < 3; i++) answer(200, {'status': 'running'}),
    ]);
    final task = await api.client.runTask(
      'x',
      maxWait: const Duration(seconds: 10),
    );
    expect(task.status, 'running');
    expect(api.pauses, [4, 4]);
  });

  test('a start that fails on the way is repeated with the same key', () async {
    final api = FakeApi([
      null,
      answer(503, 'busy'),
      answer(202, {'jobId': 'job'}),
    ]);
    expect(await api.client.startTask('x'), 'job');
    expect({
      for (var i = 0; i < 3; i++) api.body(i)['idempotencyKey'],
    }, hasLength(1));
    expect(api.pauses, [1, 2]);
  });

  test('search returns the pages with an address', () async {
    final api = FakeApi([
      answer(200, {
        'success': true,
        'data': {
          'results': [
            {'title': 'A', 'url': 'https://a.example', 'date': '2026-01-01'},
            {'title': 'without an address'},
          ],
        },
      }),
    ]);
    final found = await api.client.search('x', country: 'de');
    expect(
      [
        for (final page in found) [page.title, page.url, page.date],
      ],
      [
        ['A', 'https://a.example', '2026-01-01'],
      ],
    );
    expect(api.requests[0].url.path, '/api/v1/tools/web_search');
    expect(api.body(0), {'query': 'x', 'country': 'de'});
  });

  test('a page and a screenshot', () async {
    final api = FakeApi([
      answer(200, {
        'success': true,
        'data': {'url': 'https://a.example', 'title': 'A', 'content': '# Ä'},
      }),
      answer(200, {
        'success': true,
        'data': {'screenshotUrl': 'https://s.example', 'expiresAt': 'soon'},
      }),
    ]);
    expect((await api.client.readPage('https://a.example')).content, '# Ä');
    final shot = await api.client.screenshot(
      'https://a.example',
      fullPage: true,
    );
    expect([shot.screenshotUrl, shot.expiresAt], ['https://s.example', 'soon']);
    expect(api.body(1), {'url': 'https://a.example', 'fullPage': true});
  });

  test('a paid call is not repeated after a failure', () async {
    final api = FakeApi([
      answer(500, {'error': 'Broken'}),
      null,
    ]);
    await expectLater(
      api.client.search('x'),
      refusal('Automatio (500): Broken', 500),
    );
    expect(api.requests, hasLength(1));
    await expectLater(
      api.client.search('x'),
      refusal(startsWith('Could not reach Automatio'), null),
    );
    expect(api.requests, hasLength(2));
  });

  test('too many requests waits as long as asked', () async {
    final api = FakeApi([
      answer(429, '', {'retry-after': '7'}),
      answer(429, '', {'retry-after': '900'}),
      answer(200, noResults),
    ]);
    expect(await api.client.search('x'), isEmpty);
    expect(api.pauses, [7, 60]);
  });

  test('a refusal says what to do', () async {
    final api = FakeApi([
      answer(402, {
        'error': 'Out of credits.',
        'remedy': {'action': 'Add credits.', 'url': 'https://automatio.ai/x'},
      }),
    ]);
    await expectLater(
      api.client.me(),
      refusal(
        'Automatio (402): Out of credits. Add credits. '
        'https://automatio.ai/x',
      ),
    );
  });

  test('a failure inside an answer throws', () async {
    final api = FakeApi([
      answer(200, {'success': false, 'error': 'No such page'}),
    ]);
    await expectLater(api.client.readPage('x'), refusal('No such page'));
  });

  test('a redirect is not followed', () async {
    final api = FakeApi([
      answer(302, '', {'location': 'https://elsewhere.example'}),
    ]);
    await expectLater(api.client.me(), refusal(anything, 302));
    expect(api.requests.single.followRedirects, isFalse);
  });

  test('an answer that is not JSON throws', () async {
    final api = FakeApi([answer(200, '<html>')]);
    await expectLater(api.client.me(), refusal(contains('unexpected shape')));
  });

  test('a missing key says where to make one', () async {
    await expectLater(
      Automatio(' ').me(),
      refusal(contains('automatio.ai/integrations')),
    );
  });
}
