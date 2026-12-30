import 'dart:io';

import 'package:automatio/automatio.dart';

Future<void> main() async {
  final automatio = Automatio(Platform.environment['AUTOMATIO_API_KEY'] ?? '');
  try {
    for (final page in await automatio.search('heat pump sales Germany 2025')) {
      print('${page.title}: ${page.url}');
    }

    final page = await automatio.readPage('https://example.com');
    print(page.content);

    // Agent runs have to be switched on for the key.
    final task = await automatio.runTask(
      'Which three heat pump makers led the German market in 2025? '
      'Name your sources.',
    );
    print(task.status == 'completed' ? task.result : task.status);
  } on AutomatioException catch (error) {
    stderr.writeln(error);
  } finally {
    automatio.close();
  }
}
