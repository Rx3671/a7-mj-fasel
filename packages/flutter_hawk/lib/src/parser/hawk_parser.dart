/// HTML parsing and DOM access layer.
///
/// Provides a clean wrapper around the `html` package parser with
/// integrated content stripping and convenience query methods.
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'content_stripper.dart';

/// A parsed HTML document with optional content stripping metadata.
class HawkDocument {
  /// The underlying DOM document.
  final dom.Document document;

  /// Content stripping results (null if stripping was disabled).
  final StripResult? stripResult;

  /// Time taken to parse the document.
  final Duration parseDuration;

  const HawkDocument({
    required this.document,
    this.stripResult,
    this.parseDuration = Duration.zero,
  });

  // ──────────────────────────────────────────────
  // Query Selectors (delegated to document)
  // ──────────────────────────────────────────────

  /// Finds the first element matching [selector], or null.
  dom.Element? querySelector(String selector) =>
      document.querySelector(selector);

  /// Finds all elements matching [selector].
  List<dom.Element> querySelectorAll(String selector) =>
      document.querySelectorAll(selector);

  // ──────────────────────────────────────────────
  // Convenience Extractors
  // ──────────────────────────────────────────────

  /// Extracts text content from the first element matching [selector].
  String? textOf(String selector) =>
      document.querySelector(selector)?.text.trim();

  /// Extracts an attribute from the first element matching [selector].
  String? attrOf(String selector, String attribute) =>
      document.querySelector(selector)?.attributes[attribute];

  /// Extracts all text from elements matching [selector].
  List<String> textsOf(String selector) =>
      document.querySelectorAll(selector)
          .map((e) => e.text.trim())
          .where((t) => t.isNotEmpty)
          .toList();

  /// Extracts an attribute from all elements matching [selector].
  List<String> attrsOf(String selector, String attribute) =>
      document.querySelectorAll(selector)
          .map((e) => e.attributes[attribute])
          .whereType<String>()
          .where((v) => v.isNotEmpty)
          .toList();

  /// Extracts the innerHTML of the first element matching [selector].
  String? innerHtmlOf(String selector) =>
      document.querySelector(selector)?.innerHtml;

  /// Extracts the outerHTML of the first element matching [selector].
  String? outerHtmlOf(String selector) =>
      document.querySelector(selector)?.outerHtml;

  // ──────────────────────────────────────────────
  // Meta / OpenGraph Helpers
  // ──────────────────────────────────────────────

  /// Extracts a `<meta>` tag's `content` attribute by `name`.
  String? meta(String name) =>
      document.querySelector('meta[name="$name"]')?.attributes['content'];

  /// Extracts a `<meta>` tag's `content` attribute by `property`.
  String? metaProperty(String property) =>
      document.querySelector('meta[property="$property"]')
          ?.attributes['content'];

  /// OpenGraph title.
  String? get ogTitle => metaProperty('og:title');

  /// OpenGraph description.
  String? get ogDescription => metaProperty('og:description');

  /// OpenGraph image.
  String? get ogImage => metaProperty('og:image');

  /// Page title from `<title>` tag.
  String? get title => document.querySelector('title')?.text.trim();

  // ──────────────────────────────────────────────
  // Form / Link Helpers
  // ──────────────────────────────────────────────

  /// Extracts all links (`<a>` hrefs) from the document.
  List<String> get links =>
      document.querySelectorAll('a[href]')
          .map((a) => a.attributes['href']!)
          .toList();

  /// Extracts links matching a [pattern] in their href.
  List<String> linksMatching(String pattern) =>
      document.querySelectorAll('a[href*="$pattern"]')
          .map((a) => a.attributes['href']!)
          .toList();
}

/// Parses raw HTML into a [HawkDocument].
abstract final class HawkParser {
  /// Parses [html] into a [HawkDocument].
  ///
  /// If [optimize] is true (default), runs content stripping first
  /// to reduce parse payload.
  static HawkDocument parse(String html, {bool optimize = true}) {
    final stopwatch = Stopwatch()..start();

    StripResult? stripResult;
    String parseTarget = html;

    if (optimize) {
      stripResult = ContentStripper.strip(html);
      parseTarget = stripResult.html;
    }

    final document = html_parser.parse(parseTarget);

    stopwatch.stop();

    return HawkDocument(
      document: document,
      stripResult: stripResult,
      parseDuration: stopwatch.elapsed,
    );
  }

  /// Parses an HTML fragment (not a full document).
  static HawkDocument parseFragment(String html) {
    final stopwatch = Stopwatch()..start();
    final fragment = html_parser.parseFragment(html);

    // Wrap fragment in a document
    final doc = dom.Document();
    doc.body?.append(fragment);

    stopwatch.stop();
    return HawkDocument(
      document: doc,
      parseDuration: stopwatch.elapsed,
    );
  }
}
