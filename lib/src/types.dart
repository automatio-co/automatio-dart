/// A refused or failed call. The message says what to do about it.
class AutomatioException implements Exception {
  /// Made by the client.
  const AutomatioException(this.message, [this.status]);

  /// What happened and what fixes it.
  final String message;

  /// The HTTP status, or null when no answer came.
  final int? status;

  @override
  String toString() => message;
}

/// A task and, once it has ended, its result.
class Task {
  /// Made by the client.
  const Task(this.id, this.status, this.result, this.creditsSpent);

  /// The id of the task, which also continues its conversation.
  final String id;

  /// running, awaiting_input, completed, failed or cancelled.
  final String status;

  /// The written result, once there is one.
  final String? result;

  /// The credits it cost so far.
  final num creditsSpent;
}

/// One page found by a search.
class SearchResult {
  /// Made by the client.
  const SearchResult(this.title, this.url, this.description, this.date);

  /// The title of the page.
  final String title;

  /// The address of the page.
  final String url;

  /// A short preview.
  final String? description;

  /// The date of the page.
  final String? date;
}

/// A web page.
class Page {
  /// Made by the client.
  const Page(this.url, this.title, this.content);

  /// The address that was read.
  final String url;

  /// The title of the page.
  final String? title;

  /// The main content as Markdown.
  final String content;
}

/// A picture of a page.
class Screenshot {
  /// Made by the client.
  const Screenshot(this.screenshotUrl, this.title, this.expiresAt);

  /// A link to the picture.
  final String screenshotUrl;

  /// The title of the page.
  final String? title;

  /// When the link stops working.
  final String? expiresAt;
}
