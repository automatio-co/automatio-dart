import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'types.dart';

const _baseUrl = 'https://automatio.ai/api/v1';
const _keysUrl = 'https://automatio.ai/integrations?tab=api-keys';
const _timeout = Duration(seconds: 90);
const _poll = Duration(seconds: 4);
const _maxTries = 3;

/// Calls the API with one key.
///
/// Every method throws an [AutomatioException] when a call is refused. Keep the
/// key on a server: a key inside a mobile or web app can be read by its users.
class Automatio {
  /// Uses [apiKey], made at https://automatio.ai/integrations?tab=api-keys.
  ///
  /// [client] is an HTTP client of your own, which you close yourself. [sleep]
  /// replaces the pauses between two tries, for tests.
  Automatio(
    String apiKey, {
    http.Client? client,
    Future<void> Function(Duration)? sleep,
  }) : _apiKey = apiKey.trim(),
       _http = client ?? http.Client(),
       _ownsClient = client == null,
       _sleep = sleep ?? Future<void>.delayed;

  final String _apiKey;
  final http.Client _http;
  final bool _ownsClient;
  final Future<void> Function(Duration) _sleep;

  /// Closes the connections, unless they belong to a client of your own.
  void close() {
    if (_ownsClient) _http.close();
  }

  /// Gives a task to an agent and waits for the result.
  ///
  /// Look at [Task.status]: after [maxWait] a longer task comes back running
  /// and goes on. [waitForTask] picks it up again.
  Future<Task> runTask(
    String goal, {
    String? conversationId,
    String? model,
    String? idempotencyKey,
    Duration maxWait = const Duration(minutes: 10),
  }) async {
    final id = await startTask(
      goal,
      conversationId: conversationId,
      model: model,
      idempotencyKey: idempotencyKey,
    );
    return waitForTask(id, maxWait: maxWait);
  }

  /// Starts a task and returns its id at once.
  ///
  /// [conversationId] is the id of an earlier task, to continue its
  /// conversation. The same [idempotencyKey] again returns the same task.
  Future<String> startTask(
    String goal, {
    String? conversationId,
    String? model,
    String? idempotencyKey,
  }) async {
    final body = await _send(
      'POST',
      '/agent',
      body: {
        'goal': goal,
        // One key for this call, so a repeat after a network failure returns the
        // same task.
        'idempotencyKey': idempotencyKey ?? _newKey(),
        'conversationId': ?conversationId,
        'model': ?model,
      },
    );
    final id = _text(body['jobId']);
    if (id == null || id.isEmpty) {
      throw const AutomatioException(
        'Automatio returned an answer without a task id.',
      );
    }
    return id;
  }

  /// The status of a task and, once it has ended, its result.
  Future<Task> getTask(String id) async {
    final body = await _send('GET', '/agent/${Uri.encodeComponent(id)}');
    final credits = body['creditsSpent'];
    return Task(
      id,
      _text(body['status']) ?? '',
      _text(body['result']),
      credits is num ? credits : 0,
    );
  }

  /// Waits until a task stops running. After [maxWait] it is returned as it is
  /// and keeps running.
  Future<Task> waitForTask(
    String id, {
    Duration maxWait = const Duration(minutes: 10),
  }) async {
    var waited = Duration.zero;
    while (true) {
      final clock = Stopwatch()..start();
      final task = await getTask(id);
      waited += clock.elapsed;
      if (task.status != 'running' || waited + _poll > maxWait) return task;
      await _sleep(_poll);
      waited += _poll;
    }
  }

  /// Searches the web. [country] and [language] are two-letter codes, for
  /// example "de".
  Future<List<SearchResult>> search(
    String query, {
    String? country,
    String? language,
  }) async {
    final data = await _tool('web_search', {
      'query': query,
      'country': ?country,
      'language': ?language,
    });
    final rows = data['results'];
    return [
      if (rows is List)
        for (final row in rows)
          if (row is Map && row['url'] is String)
            SearchResult(
              _text(row['title']) ?? '',
              row['url'] as String,
              _text(row['description']),
              _text(row['date']),
            ),
    ];
  }

  /// Reads one page as Markdown.
  Future<Page> readPage(String url) async {
    final data = await _tool('web_read_url', {'url': url});
    return Page(
      _text(data['url']) ?? url,
      _text(data['title']),
      _text(data['content']) ?? '',
    );
  }

  /// Takes a picture of a page. [device] is "desktop", "tablet" or "mobile".
  Future<Screenshot> screenshot(
    String url, {
    String? device,
    bool fullPage = false,
  }) async {
    final data = await _tool('web_screenshot', {
      'url': url,
      'device': ?device,
      if (fullPage) 'fullPage': true,
    });
    return Screenshot(
      _text(data['screenshotUrl']) ?? '',
      _text(data['title']),
      _text(data['expiresAt']),
    );
  }

  /// What the key may do and its limits. Free, so it is the call that tests a
  /// key.
  Future<Map<String, Object?>> me() => _send('GET', '/me');

  Future<Map<String, Object?>> _tool(
    String name,
    Map<String, Object?> params,
  ) async {
    // Not repeated after a failure: the first call may have been done and paid.
    final body = await _send(
      'POST',
      '/tools/$name',
      body: params,
      repeatable: false,
    );
    final data = body['data'];
    if (body['success'] == false || data is! Map<String, Object?>) {
      throw AutomatioException(
        _text(body['error']) ?? 'Automatio returned an answer without data.',
      );
    }
    return data;
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    bool repeatable = true,
  }) async {
    if (_apiKey.isEmpty) {
      throw const AutomatioException(
        'No Automatio API key. Create one at $_keysUrl.',
      );
    }
    for (var attempt = 1; ; attempt++) {
      http.Response? response;
      Object? failure;
      try {
        response = await _request(method, path, body).timeout(_timeout);
      } on http.ClientException catch (error) {
        failure = error;
      } on TimeoutException catch (error) {
        failure = error;
      }
      if (response != null && response.statusCode ~/ 100 == 2) {
        return _json(response) ??
            (throw AutomatioException(
              'Automatio returned an answer in an unexpected shape.',
              response.statusCode,
            ));
      }
      final pause = _pauseBeforeNext(response, attempt, repeatable);
      if (pause == null) throw _refusal(response, failure);
      await _sleep(pause);
    }
  }

  Future<http.Response> _request(
    String method,
    String path,
    Map<String, Object?>? body,
  ) async {
    final request = http.Request(method, Uri.parse('$_baseUrl$path'))
      // So the key goes to automatio.ai only.
      ..followRedirects = false
      ..headers.addAll({
        'authorization': 'Bearer $_apiKey',
        'content-type': 'application/json',
        'accept': 'application/json',
      });
    if (body != null) request.body = jsonEncode(body);
    return http.Response.fromStream(await _http.send(request));
  }
}

String _newKey() {
  final random = Random.secure();
  return 'dart-${[for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
}

/// How long to wait before the next try, or null when there is none.
Duration? _pauseBeforeNext(
  http.Response? response,
  int attempt,
  bool repeatable,
) {
  if (attempt == _maxTries) return null;
  if (response == null || response.statusCode >= 500) {
    return repeatable ? Duration(seconds: attempt) : null;
  }
  if (response.statusCode != 429) return null;
  final asked = int.tryParse(response.headers['retry-after'] ?? '');
  return Duration(seconds: asked?.clamp(0, 60) ?? attempt);
}

AutomatioException _refusal(http.Response? response, Object? failure) {
  if (response == null) {
    return AutomatioException(
      'Could not reach Automatio: ${failure.runtimeType}',
    );
  }
  final body = _json(response) ?? const {};
  final remedy = body['remedy'];
  final parts = [
    _text(body['error']) ?? 'The call was refused.',
    if (remedy is Map) ...[_text(remedy['action']), _text(remedy['url'])],
  ].nonNulls;
  return AutomatioException(
    'Automatio (${response.statusCode}): ${parts.join(' ')}',
    response.statusCode,
  );
}

Map<String, Object?>? _json(http.Response response) {
  try {
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    return body is Map<String, Object?> ? body : null;
  } on FormatException {
    return null;
  }
}

String? _text(Object? value) => value is String ? value : null;
