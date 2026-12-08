import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/base_service.dart';

/// Shared utility for parsing HTML elements into App Models
class HtmlParser {
  /// Extracts an ID from a URL (e.g., matching /?p=123 or /episodes/123)
  static String? extractIdFromUrl(String url) {
    if (url.isEmpty) return null;

    final pMatch = RegExp(r'[?&]p=(\d+)').firstMatch(url);
    if (pMatch != null) return pMatch.group(1);

    final parts = url.split('/');
    for (var i = parts.length - 1; i >= 0; i--) {
      if (parts[i].isNotEmpty) {
        final numMatch = RegExp(r'^(\d+)$').firstMatch(parts[i]);
        if (numMatch != null) return numMatch.group(1);
      }
    }
    return null;
  }

  /// Parses standard movie/series cards from an HTML document or element
  static List<Movie> parseMovies(dynamic documentOrElement) {
    final posts = documentOrElement.querySelectorAll(
      'div.post-div, div.block-post, div.Card-item, .Card-item.movie-poster, div.item, div.Fullwidth-slider-item',
    );

    List<Movie> movies = [];
    for (var post in posts) {
      String? imageUrl;
      String? link;
      String title = 'Unknown';

      // 1. Background image div
      final bgDiv = post.querySelector('.image-background');
      if (bgDiv != null) {
        final style = bgDiv.attributes['style'];
        if (style != null && style.contains('url')) {
          final match = RegExp(r"url\([']?(.*?)[']?\)").firstMatch(style);
          if (match != null) imageUrl = match.group(1);
        }
      }

      // 2. Img tag fallback
      if (imageUrl == null) {
        var imgTag = post.querySelector('img');
        imageUrl =
            imgTag?.attributes['data-image'] ??
            imgTag?.attributes['data-src'] ??
            imgTag?.attributes['src'];
      }

      // 3. Links and Titles
      final aTag = post.localName == 'a' ? post : post.querySelector('a');
      if (post.classes.contains('Fullwidth-slider-item')) {
        var titleLink = post.querySelector('.details-title a');
        link = titleLink?.attributes['href'];
        title = titleLink?.text.trim() ?? 'Featured';
        link ??= post.querySelector('.playnow-button a')?.attributes['href'];
      } else {
        link = aTag?.attributes['href'];
        var titleDiv = post.querySelector(
          '.post-title, .title, .h3, .back-title h1',
        );
        title =
            titleDiv?.text.trim() ??
            post.querySelector('.mobile-text span')?.text.trim() ??
            post.querySelector('img')?.attributes['alt'] ??
            'Unknown';
      }

      // 4. Progress Bar (if watched)
      double? resumePercentage;
      final theBar = post.querySelector('.bottom-progress-bar .the-bar');
      if (theBar != null) {
        final style = theBar.attributes['style'] ?? '';
        final match = RegExp(r'width\s*:\s*(\d+)%').firstMatch(style);
        if (match != null) {
          resumePercentage = int.parse(match.group(1)!) / 100.0;
        }
      }

      // 5. Deletion Data
      String? dataTitle;
      String? dataEpisode;
      String? dataType;
      String? dataSection;
      String? dataPlayback;
      final removeBtn =
          post.querySelector('.remove-button.continue') ??
          post.querySelector('.remove-button');
      if (removeBtn != null) {
        dataTitle = removeBtn.attributes['data-title'];
        dataEpisode = removeBtn.attributes['data-episode'];
        dataType = removeBtn.attributes['data-type'];
        dataSection = removeBtn.attributes['data-section'];
        dataPlayback = removeBtn.attributes['data-playback'];
      }

      // Weekly/latest cards need not have a remove button. Keep their explicit
      // playback metadata too; a /watch/ URL alone can also be a movie.
      dataType ??=
          post.attributes['data-type'] ?? aTag?.attributes['data-type'];
      dataEpisode ??=
          post.attributes['data-episode'] ??
          aTag?.attributes['data-episode'] ??
          post.querySelector('.episode-title, .ep-title')?.text.trim();
      if (dataType == null || dataType.isEmpty) {
        final uri = Uri.tryParse(link ?? '');
        final path = uri?.path.toLowerCase() ?? '';
        final episodeLabel = '$title ${dataEpisode ?? ''}';
        if ((uri?.queryParameters.containsKey('episode_id') ?? false) ||
            (uri?.queryParameters.containsKey('season_id') ?? false) ||
            path.startsWith('/episode/') ||
            path.startsWith('/episodes/') ||
            path.startsWith('/series/') ||
            RegExp(
              r'الحلقة|الحلقه|الموسم|\bEpisode\s+\d+',
              caseSensitive: false,
            ).hasMatch(episodeLabel)) {
          dataType = 'series';
        }
      }

      // 6. Genres (for AI tracking)
      List<String> genres = [];
      final genresEl = post.querySelector('.genres');
      if (genresEl != null) {
        genres = genresEl
            .querySelectorAll('i')
            .map((i) => i.text.trim())
            .toList();
      }

      if (imageUrl != null && link != null && imageUrl.isNotEmpty) {
        if (imageUrl.startsWith('//')) {
          imageUrl = 'https:$imageUrl';
        } else if (!imageUrl.startsWith('http')) {
          imageUrl = imageUrl.startsWith('/')
              ? '${BaseService.baseUrl}$imageUrl'
              : '${BaseService.baseUrl}/$imageUrl';
        }
        imageUrl = imageUrl.replaceAll("'", "").replaceAll('"', "");

        if (Uri.tryParse(imageUrl)?.hasAbsolutePath == true) {
          movies.add(
            Movie(
              title: title,
              imageUrl: imageUrl,
              contentUrl: link,
              resumePercentage: resumePercentage,
              dataTitle: dataTitle,
              dataEpisode: dataEpisode,
              dataType: dataType,
              dataSection: dataSection,
              dataAction: 'remove',
              dataPlayback: dataPlayback,
              genres: genres,
            ),
          );
        }
      }
    }
    return movies;
  }

  /// Parses episodes from an HTML document or element
  static List<Episode> extractEpisodes(dynamic documentOrElement) {
    List<Episode> eps = [];
    final addedUrls = <String>{};

    var episodeLinks = documentOrElement.querySelectorAll('a[href*="/watch/"]');

    for (var link in episodeLinks) {
      String url = link.attributes['href'] ?? '';
      if (url.isEmpty || addedUrls.contains(url)) continue;

      String epTitle = '';
      var titleEl = link.querySelector('.episode-title');
      if (titleEl != null) {
        epTitle = titleEl.text.trim();
      } else {
        var altEl =
            link.querySelector('.ep-title') ?? link.querySelector('.title');
        epTitle = altEl?.text.trim() ?? link.text.trim();
      }

      if (!epTitle.contains('الحلقة') &&
          !epTitle.contains('EP') &&
          !epTitle.contains('Episode')) {
        if (!link.text.contains('الحلقة') && !link.text.contains('Episode')) {
          continue;
        }
      }

      addedUrls.add(url);

      String? imageUrl = link.querySelector('img')?.attributes['src'];
      if (imageUrl == null) {
        var bgDiv =
            link.querySelector('.image-background') ??
            link.parent?.querySelector('.image-background');
        if (bgDiv != null) {
          final style = bgDiv.attributes['style'];
          if (style != null && style.contains('url')) {
            final match = RegExp(r"url\([']?(.*?)[']?\)").firstMatch(style);
            if (match != null) imageUrl = match.group(1);
          }
        }
      }

      if (imageUrl != null) {
        imageUrl = imageUrl.replaceAll("'", "").replaceAll('"', "");
        if (imageUrl.startsWith('//')) imageUrl = 'https:$imageUrl';
      }

      String? duration =
          link.querySelector('.episode-time')?.text.trim() ??
          link.querySelector('.time')?.text.trim() ??
          link.querySelector('.duration')?.text.trim();

      epTitle = epTitle.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (duration != null && duration.isNotEmpty) {
        epTitle = epTitle.replaceAll(duration, '').trim();
      }

      if (epTitle.length > 3) {
        final repeatRegex = RegExp(r'^(.+?)\s+\1$', caseSensitive: false);
        final match = repeatRegex.firstMatch(epTitle);
        if (match != null) epTitle = match.group(1)!.trim();
      }

      eps.add(
        Episode(
          title: epTitle,
          watchUrl: url,
          imageUrl: imageUrl,
          duration: duration,
        ),
      );
    }
    return eps;
  }

  /// Parses featured hero content (sliders) from an HTML document or element
  static List<FeaturedContent> extractFeaturedContent(
    dynamic documentOrElement,
  ) {
    var sliderItems = documentOrElement.querySelectorAll(
      '.Fullwidth-slider-item, .swiper-slide .Fullwidth-slider-item, .slider-item .Fullwidth-slider-item, .post-item, .col-item',
    );

    List<FeaturedContent> featured = [];

    for (var item in sliderItems) {
      String? backdropUrl;
      String title = 'Unknown';
      String? contentUrl;
      String? category;
      String description = '';
      String? year;
      String? rating;
      String? ageRating;
      List<String> genres = [];
      String? watchUrl;

      var bgDiv =
          item.querySelector('.image-background') ??
          item.querySelector('.Fullwidth-slider-background .image-background');

      if (bgDiv != null) {
        final style = bgDiv.attributes['style'];
        if (style != null && style.contains('url')) {
          final match = RegExp(r'''url\(['"]?(.*?)['"]?\)''').firstMatch(style);
          if (match != null) {
            backdropUrl = match.group(1)?.trim();
          }
        }
      }

      title =
          item.querySelector('.details-title .title h1 a')?.text.trim() ??
          item.querySelector('.details-title h1 a')?.text.trim() ??
          item.querySelector('.title h1 a')?.text.trim() ??
          'Unknown';

      contentUrl =
          item
              .querySelector('.details-title .title h1 a')
              ?.attributes['href'] ??
          item.querySelector('.more-info-button a')?.attributes['href'] ??
          item.querySelector('.playnow-button a')?.attributes['href'];

      category = item.querySelector('.details-title .type a')?.text.trim();
      description = item.querySelector('.details-story p')?.text.trim() ?? '';
      if (description.contains('المزيد')) {
        description = description.replaceAll('المزيد', '').trim();
      }

      year = item.querySelector('.details-meta .year')?.text.trim();
      rating = item
          .querySelector('.details-meta .imdb')
          ?.text
          .replaceAll('IMDb', '')
          .trim();
      ageRating = item.querySelector('.details-meta .age')?.text.trim();

      final genresSpan = item.querySelector('.details-meta .genres');
      if (genresSpan != null) {
        genres = genresSpan
            .querySelectorAll('i')
            .map((e) => e.text.trim())
            .toList()
            .cast<String>();
      }

      watchUrl = item.querySelector('.playnow-button a')?.attributes['href'];
      String? watchSubtext = item
          .querySelector('.playnow-button .sub-text')
          ?.text
          .trim();

      final myListBtn = item.querySelector('.mylist-button');
      String? contentType = myListBtn?.attributes['data-type'];
      String? section = myListBtn?.attributes['data-section'];

      if (backdropUrl == null || backdropUrl.isEmpty) continue;
      if (contentUrl == null && watchUrl == null) continue;
      // Use watchUrl as contentUrl fallback if title or hero details were misnested
      contentUrl ??= watchUrl;

      if (backdropUrl.startsWith('//')) {
        backdropUrl = 'https:$backdropUrl';
      }

      featured.add(
        FeaturedContent(
          title: title,
          description: description,
          backdropUrl: backdropUrl,
          category: category,
          year: year,
          rating: rating,
          ageRating: ageRating,
          genres: genres,
          contentUrl: contentUrl!,
          watchUrl: watchUrl,
          watchSubtext: watchSubtext,
          contentType: contentType,
          section: section,
        ),
      );
    }

    return featured;
  }
}
