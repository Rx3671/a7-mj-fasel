/// Meta tag and OpenGraph data extractor.
library;

import '../parser/hawk_parser.dart';
import 'base_extractor.dart';

/// Extracted metadata from a page.
class PageMetadata {
  final String? title;
  final String? description;
  final String? ogTitle;
  final String? ogDescription;
  final String? ogImage;
  final String? ogUrl;
  final String? ogType;
  final String? canonical;
  final Map<String, String> allMeta;

  const PageMetadata({
    this.title,
    this.description,
    this.ogTitle,
    this.ogDescription,
    this.ogImage,
    this.ogUrl,
    this.ogType,
    this.canonical,
    this.allMeta = const {},
  });

  @override
  String toString() =>
      'PageMetadata(title: ${ogTitle ?? title}, image: $ogImage)';
}

class MetaExtractor implements BaseExtractor<PageMetadata> {
  const MetaExtractor();

  @override
  String get name => 'MetaExtractor';

  @override
  Future<PageMetadata> extract(String html) async {
    final doc = HawkParser.parse(html, optimize: false);
    final allMeta = <String, String>{};

    // Collect all meta tags
    for (final meta in doc.querySelectorAll('meta')) {
      final name =
          meta.attributes['name'] ?? meta.attributes['property'] ?? '';
      final content = meta.attributes['content'] ?? '';
      if (name.isNotEmpty && content.isNotEmpty) {
        allMeta[name] = content;
      }
    }

    return PageMetadata(
      title: doc.title,
      description: allMeta['description'],
      ogTitle: allMeta['og:title'],
      ogDescription: allMeta['og:description'],
      ogImage: allMeta['og:image'],
      ogUrl: allMeta['og:url'],
      ogType: allMeta['og:type'],
      canonical: doc.attrOf('link[rel="canonical"]', 'href'),
      allMeta: allMeta,
    );
  }
}
