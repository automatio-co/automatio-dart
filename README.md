A small client for the [Automatio](https://automatio.ai) API: give an AI agent a task and get its result, search the web, read a page, take a screenshot.

```bash
dart pub add automatio
```

Create an API key at [automatio.ai/integrations](https://automatio.ai/integrations?tab=api-keys). For tasks, switch on agent runs for the key.

```dart
import 'dart:io';
import 'package:automatio/automatio.dart';

Future<void> main() async {
  final automatio = Automatio(Platform.environment['AUTOMATIO_API_KEY']!);

  final task = await automatio.runTask(
    'Which three heat pump makers led the German market in 2025? Name your sources.',
  );
  if (task.status == 'completed') print(task.result);

  final pages = await automatio.search('heat pump sales Germany 2025', country: 'de');
  final page = await automatio.readPage(pages.first.url); // Markdown
  final shot = await automatio.screenshot(page.url, fullPage: true);
  print(shot.screenshotUrl);

  automatio.close();
}
```

| Method | What it does |
|---|---|
| `runTask(goal)` | Gives a goal to an agent and waits for the result |
| `startTask(goal)`, `getTask(id)`, `waitForTask(id)` | The same in steps |
| `search(query, country:, language:)` | Searches the web |
| `readPage(url)` | Reads one page as Markdown |
| `screenshot(url, device:, fullPage:)` | Takes a picture of a page. The link works for a limited time, see `expiresAt` |
| `me()` | What the key may do. Free, so it is a good first call |

A task can take several minutes. `runTask` waits up to ten (`maxWait`); a longer task comes back with the status `running` and goes on, and `waitForTask` picks it up again. `conversationId: task.id` continues a finished one.

A refused call throws an `AutomatioException`, whose message says what fixes it. Too many requests are waited out. A search, a page or a screenshot is not repeated after a failure, because the first call may have been done and paid.

Use it on a server or in a command-line tool. A key inside a Flutter app can be read by the people who use the app, and calls spend credits of the key's owner. Prices are in the [API documentation](https://automatio.ai/api-docs).

MIT licence. Questions: support@automatio.ai
