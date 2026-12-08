import 'dart:math';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/watchlist_store.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';

class RecommendationResult {
  final List<Movie> recommendedMovies;
  final List<Movie> recommendedSeries;
  final Map<String, double> tasteProfile;

  RecommendationResult({
    required this.recommendedMovies,
    required this.recommendedSeries,
    required this.tasteProfile,
  });
}

class RecommendationEngine {
  /// معامل اضمحلال الأثر الزمني للتاريخ (Time Decay Lambda)
  static const double _decayLambda = 0.08;

  /// أوزان المفضلة والتاريخ
  static const double _weightFavorite = 2.5;
  static const double _weightHistory = 1.2;

  /// قائمة بالتصنيفات المعروفة لضمان أبعاد المتجه (Genre Dictionary)
  static const List<String> _genreDictionary = [
    'أكشن',
    'مغامرة',
    'دراما',
    'كوميدي',
    'رعب',
    'خيال علمي',
    'رومانس',
    'رومانسية',
    'وثائقي',
    'انمي',
    'أنمي',
    'كوري',
    'جريمة',
    'غموض',
    'إثارة',
    'حرب',
    'عائلي',
    'خيالي',
    'سيرة ذاتية',
    'رياضة',
    'موسيقى',
    'تاريخي',
  ];

  /// توليد متجه التصنيف لعمل معين
  static Map<String, double> _getItemGenreVector(
    List<String> genres,
    String title,
  ) {
    final vector = <String, double>{};
    for (final genre in _genreDictionary) {
      vector[genre] = 0.0;
    }

    // 1. استخدام التصنيفات الصريحة الممررة
    for (final g in genres) {
      final trimmed = g.trim();
      if (_genreDictionary.contains(trimmed)) {
        vector[trimmed] = 1.0;
      }
      // دمج المترادفات
      if (trimmed == 'رومانسية' && _genreDictionary.contains('رومانس')) {
        vector['رومانس'] = 1.0;
      }
      if (trimmed == 'أنمي' && _genreDictionary.contains('انمي')) {
        vector['انمي'] = 1.0;
      }
    }

    // 2. مطابقة الكلمات الدلالية في العنوان كخيار احتياطي ذكي (موسّع)
    final titleLower = title.toLowerCase();

    // أكشن / Action
    if (titleLower.contains('أكشن') || titleLower.contains('action')) {
      vector['أكشن'] = 1.0;
    }
    // مغامرة / Adventure
    if (titleLower.contains('مغامر') || titleLower.contains('adventure')) {
      vector['مغامرة'] = 1.0;
    }
    // دراما / Drama
    if (titleLower.contains('دراما') || titleLower.contains('drama')) {
      vector['دراما'] = 1.0;
    }
    // كوميدي / Comedy
    if (titleLower.contains('كوميد') ||
        titleLower.contains('comedy') ||
        titleLower.contains('funny')) {
      vector['كوميدي'] = 1.0;
    }
    // رعب / Horror
    if (titleLower.contains('رعب') ||
        titleLower.contains('horror') ||
        titleLower.contains('scary')) {
      vector['رعب'] = 1.0;
    }
    // خيال علمي / Sci-Fi
    if (titleLower.contains('خيال علمي') ||
        titleLower.contains('sci-fi') ||
        titleLower.contains('science fiction')) {
      vector['خيال علمي'] = 1.0;
    }
    // رومانس / Romance
    if (titleLower.contains('رومانس') ||
        titleLower.contains('رومانسي') ||
        titleLower.contains('romance') ||
        titleLower.contains('romantic') ||
        titleLower.contains('love')) {
      vector['رومانس'] = 1.0;
    }
    // وثائقي / Documentary
    if (titleLower.contains('وثائقي') || titleLower.contains('documentary')) {
      vector['وثائقي'] = 1.0;
    }
    // انمي / Anime
    if (titleLower.contains('انمي') ||
        titleLower.contains('أنمي') ||
        titleLower.contains('anime')) {
      vector['انمي'] = 1.0;
    }
    // كوري / Korean
    if (titleLower.contains('كوري') ||
        titleLower.contains('korean') ||
        titleLower.contains('k-drama')) {
      vector['كوري'] = 1.0;
    }
    // جريمة / Crime
    if (titleLower.contains('جريم') ||
        titleLower.contains('crime') ||
        titleLower.contains('criminal')) {
      vector['جريمة'] = 1.0;
    }
    // غموض / Mystery
    if (titleLower.contains('غموض') ||
        titleLower.contains('mystery') ||
        titleLower.contains('mysterious')) {
      vector['غموض'] = 1.0;
    }
    // إثارة / Thriller
    if (titleLower.contains('إثارة') ||
        titleLower.contains('thriller') ||
        titleLower.contains('suspense')) {
      vector['إثارة'] = 1.0;
    }
    // حرب / War
    if (titleLower.contains('حرب') ||
        titleLower.contains('war') ||
        titleLower.contains('battle') ||
        titleLower.contains('military')) {
      vector['حرب'] = 1.0;
    }
    // عائلي / Family
    if (titleLower.contains('عائلي') ||
        titleLower.contains('family') ||
        titleLower.contains('kids')) {
      vector['عائلي'] = 1.0;
    }
    // خيالي / Fantasy
    if (titleLower.contains('خيالي') ||
        titleLower.contains('fantasy') ||
        titleLower.contains('magic')) {
      vector['خيالي'] = 1.0;
    }
    // تاريخي / Historical
    if (titleLower.contains('تاريخي') || titleLower.contains('histor')) {
      vector['تاريخي'] = 1.0;
    }
    // رياضة / Sport
    if (titleLower.contains('رياض') ||
        titleLower.contains('sport') ||
        titleLower.contains('football') ||
        titleLower.contains('boxing')) {
      vector['رياضة'] = 1.0;
    }

    return vector;
  }

  /// حساب جيب التمام بين متحهين (Cosine Similarity)
  static double _calculateCosineSimilarity(
    Map<String, double> v1,
    Map<String, double> v2,
  ) {
    double dotProduct = 0.0;
    double normA = 0.0;
    double normB = 0.0;

    for (final key in _genreDictionary) {
      final a = v1[key] ?? 0.0;
      final b = v2[key] ?? 0.0;
      dotProduct += a * b;
      normA += a * a;
      normB += b * b;
    }

    if (normA == 0.0 || normB == 0.0) return 0.0;
    return dotProduct / (sqrt(normA) * sqrt(normB));
  }

  /// تصنيف العمل كمسلسل أو فيلم
  static bool _isSeries(Movie candidate) {
    return candidate.dataType == 'series' ||
        candidate.dataType == 'anime' ||
        candidate.contentUrl.contains('/series/') ||
        candidate.contentUrl.contains('/anime/');
  }

  static Movie _movieFromResume(ResumeEntry entry) {
    final percentage = entry.durationMs > 0
        ? (entry.positionMs / entry.durationMs * 100)
              .clamp(0.0, 100.0)
              .toDouble()
        : null;
    return Movie(
      title: entry.title,
      imageUrl: entry.posterUrl ?? '',
      contentUrl: entry.watchUrl ?? '',
      resumePercentage: percentage,
      dataType: entry.isSeries ? 'series' : 'movie',
      dataEpisode: entry.episode?.toString(),
    );
  }

  /// بناء التوصيات الذكية محلياً
  static Future<RecommendationResult> buildRecommendations({
    required FaselService service,
    required List<Movie> poolCandidates,
  }) async {
    // Personalization seeds are local-account data only. Never fetch watchlist
    // or history from the shared FixedAccount transport profile.
    final localData = await Future.wait([
      WatchlistStore.all(),
      ResumeStore.all(),
      ResumeStore.finished(),
    ]);

    final watchlist = localData[0] as List<Movie>;
    final resumeHistory = localData[1] as List<ResumeEntry>;
    final finishedHistory = localData[2] as List<ResumeEntry>;
    final history = [...resumeHistory, ...finishedHistory]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final historyMovies = history.map(_movieFromResume).toList();

    AppLogger.info(
      'RecommendationService',
      'Watchlist: ${watchlist.length} items, History: ${history.length} items',
    );

    // جلب تصنيفات الأعمال الأبرز بالتوازي لضمان دقة النظام
    // تخطي روابط /watch/ لأنها صفحات مشغل بدون معلومات تصنيف
    final topDetailsFutures = <Future<ContentDetails?>>[];
    final detailItems = <Movie>[];

    // أولوية: عناصر المفضلة (لديها روابط /title/ صحيحة)
    for (final item in [...watchlist.take(8), ...historyMovies.take(5)]) {
      // تخطي روابط المشغل — لا تحتوي على بيانات التصنيف
      if (item.contentUrl.contains('/watch/')) continue;
      if (detailItems.length >= 8) break;
      detailItems.add(item);
    }

    for (final item in detailItems) {
      topDetailsFutures.add(
        service.fetchDetails(item.contentUrl).catchError((_) => null),
      );
    }
    final topDetails = await Future.wait(topDetailsFutures);
    final Map<String, List<String>> itemGenresMap = {};
    for (int idx = 0; idx < detailItems.length; idx++) {
      final item = detailItems[idx];
      final details = topDetails[idx];
      if (details != null && details.genres.isNotEmpty) {
        itemGenresMap[item.contentUrl] = details.genres;
        AppLogger.debug(
          'RecommendationService',
          'Genres for "${item.title}": ${details.genres}',
        );
      }
    }

    // 2. بناء متجه المستخدم التراكمي (User Profile Vector)
    final userVector = <String, double>{};
    for (final genre in _genreDictionary) {
      userVector[genre] = 0.0;
    }

    // أ) معالجة أعمال المفضلة (وزن أعلى وثابت)
    for (final item in watchlist) {
      final genres = itemGenresMap[item.contentUrl] ?? item.genres;
      final itemVector = _getItemGenreVector(genres, item.title);
      itemVector.forEach((genre, val) {
        if (val > 0) {
          userVector[genre] =
              (userVector[genre] ?? 0.0) + (val * _weightFavorite);
        }
      });
    }

    // ب) معالجة التاريخ مع معامل اضمحلال الأثر الزمني ونسبة الاكتمال
    for (int i = 0; i < historyMovies.length; i++) {
      final item = historyMovies[i];
      final rank = i; // الترتيب التاريخي (0 هو الأحدث)
      final timeDecay = exp(-_decayLambda * rank);
      final completionRatio =
          (item.resumePercentage ?? 80.0) / 100.0; // افتراض 80% إذا لم يحدد

      final genres = itemGenresMap[item.contentUrl] ?? item.genres;
      final itemVector = _getItemGenreVector(genres, item.title);
      itemVector.forEach((genre, val) {
        if (val > 0) {
          userVector[genre] =
              (userVector[genre] ?? 0.0) +
              (val * _weightHistory * timeDecay * completionRatio);
        }
      });
    }

    // حساب المجموع الكلي لتوليد "بصمة الاهتمام" النسبية (Normalized Taste Profile)
    double sumOfUserVector = 0.0;
    userVector.forEach((_, val) => sumOfUserVector += val);

    final tasteProfile = <String, double>{};
    if (sumOfUserVector > 0) {
      userVector.forEach((genre, val) {
        if (val > 0) {
          tasteProfile[genre] = val / sumOfUserVector;
        }
      });
    }

    AppLogger.debug(
      'RecommendationService',
      'User taste profile: $tasteProfile',
    );

    // 3. تجميع المرشحين وتصنيفهم (Candidate Generation and Scoring)
    final uniqueCandidates = <String, Movie>{};
    for (final c in poolCandidates) {
      final id = FaselService.extractIdFromUrl(c.contentUrl);
      if (id != null && id.isNotEmpty) {
        uniqueCandidates[id] = c;
      }
    }

    AppLogger.debug(
      'RecommendationService',
      'Pool candidates: ${uniqueCandidates.length} unique items',
    );

    // استثناء الأعمال المشاهدة بالكامل
    final watchedUrls = <String>{};
    for (final movie in historyMovies) {
      watchedUrls.add(movie.contentUrl);
    }
    for (final m in watchlist) {
      watchedUrls.add(m.contentUrl);
    }

    final scoredMovies = <_ScoredMovie>[];
    final scoredSeries = <_ScoredMovie>[];

    for (final candidate in uniqueCandidates.values) {
      // تخطي الأعمال المشاهدة مسبقاً لمنع التكرار
      if (watchedUrls.contains(candidate.contentUrl)) continue;

      final candVector = _getItemGenreVector(candidate.genres, candidate.title);
      final similarity = _calculateCosineSimilarity(userVector, candVector);

      if (similarity > 0.0) {
        final scored = _ScoredMovie(movie: candidate, score: similarity);

        if (_isSeries(candidate)) {
          scoredSeries.add(scored);
        } else {
          scoredMovies.add(scored);
        }
      }
    }

    // فرز المقترحات تنازلياً حسب درجة الذكاء
    scoredMovies.sort((a, b) => b.score.compareTo(a.score));
    scoredSeries.sort((a, b) => b.score.compareTo(a.score));

    AppLogger.info(
      'RecommendationService',
      'Cosine scored: ${scoredMovies.length} movies, ${scoredSeries.length} series',
    );

    // 4. خطة احتياطية: إذا لم ينتج جيب التمام أي نتائج، نعرض محتوى متنوع من المسبح
    if (scoredMovies.isEmpty &&
        scoredSeries.isEmpty &&
        uniqueCandidates.isNotEmpty) {
      AppLogger.warning(
        'RecommendationService',
        'Cosine produced no results — falling back to diverse pool sampling',
      );

      final fallbackCandidates = uniqueCandidates.values
          .where((c) => !watchedUrls.contains(c.contentUrl))
          .toList();
      fallbackCandidates.shuffle(Random());

      final fallbackMovies = <Movie>[];
      final fallbackSeries = <Movie>[];

      for (final c in fallbackCandidates) {
        if (_isSeries(c)) {
          fallbackSeries.add(c);
        } else {
          fallbackMovies.add(c);
        }
      }

      // إذا كل المرشحين في فئة واحدة، وزّعهم بالتساوي
      if (fallbackMovies.isEmpty && fallbackSeries.isNotEmpty) {
        final half = fallbackSeries.length ~/ 2;
        fallbackMovies.addAll(fallbackSeries.sublist(half));
        fallbackSeries.removeRange(half, fallbackSeries.length);
      } else if (fallbackSeries.isEmpty && fallbackMovies.isNotEmpty) {
        final half = fallbackMovies.length ~/ 2;
        fallbackSeries.addAll(fallbackMovies.sublist(half));
        fallbackMovies.removeRange(half, fallbackMovies.length);
      }

      return RecommendationResult(
        recommendedMovies: fallbackMovies,
        recommendedSeries: fallbackSeries,
        tasteProfile: tasteProfile,
      );
    }

    return RecommendationResult(
      recommendedMovies: scoredMovies.map((s) => s.movie).toList(),
      recommendedSeries: scoredSeries.map((s) => s.movie).toList(),
      tasteProfile: tasteProfile,
    );
  }
}

class _ScoredMovie {
  final Movie movie;
  final double score;

  _ScoredMovie({required this.movie, required this.score});
}
