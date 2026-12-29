export 'watch_progress_snapshot.dart';

enum ContentSource { faselPlus, shooflive }

class UserProfile {
  final String uuid;
  final String name;
  final String avatarUrl;

  UserProfile({
    required this.uuid,
    required this.name,
    required this.avatarUrl,
  });
}

class UserAccountInfo {
  final String firstName;
  final String lastName;
  final String email;
  final String phone;
  final String pin;

  UserAccountInfo({
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.phone,
    required this.pin,
  });
}

class AccountUserProfile {
  final String name;
  final String? subtitle;
  final String avatarUrl;
  final String? editUrl;
  final bool isPrimary;

  AccountUserProfile({
    required this.name,
    this.subtitle,
    required this.avatarUrl,
    this.editUrl,
    this.isPrimary = false,
  });
}

class AccountDevice {
  final String id;
  final String name;
  final String iconUrl;
  final String metadata;
  final bool isCurrent;
  final bool canDelete;
  final String? cooldownNotice;

  AccountDevice({
    required this.id,
    required this.name,
    required this.iconUrl,
    required this.metadata,
    this.isCurrent = false,
    this.canDelete = false,
    this.cooldownNotice,
  });
}

class AccountMembership {
  final String planTitle;
  final String status;
  final String duration;
  final String expiryText;

  AccountMembership({
    required this.planTitle,
    required this.status,
    required this.duration,
    required this.expiryText,
  });
}

class AccountSettingsBundle {
  final UserAccountInfo accountInfo;
  final List<AccountUserProfile> profiles;
  final List<AccountDevice> devices;
  final AccountMembership? membership;

  AccountSettingsBundle({
    required this.accountInfo,
    this.profiles = const [],
    this.devices = const [],
    this.membership,
  });
}

class SliderSection {
  final String title;
  final String requestKey;

  final List<Movie> initialMovies;

  SliderSection({
    required this.title,
    required this.requestKey,
    this.initialMovies = const [],
  });
}

class Movie {
  final String title;
  final String imageUrl;
  final String contentUrl; // This is the /title/123 URL
  final double? resumePercentage;

  // Deletion attributes
  final String? dataTitle;
  final String? dataEpisode;
  final String? dataType;
  final String? dataSection;
  final String? dataAction;
  final String? dataPlayback;
  final List<String> genres;
  final String? sourceCategory;
  final bool isUpcoming;
  final ContentSource source;

  Movie({
    required this.title,
    required this.imageUrl,
    required this.contentUrl,
    this.resumePercentage,
    this.dataTitle,
    this.dataEpisode,
    this.dataType,
    this.dataSection,
    this.dataAction,
    this.dataPlayback,
    this.genres = const [],
    this.sourceCategory,
    this.isUpcoming = false,
    this.source = ContentSource.faselPlus,
  });
}

class ContentDetails {
  final String title;
  final String description;
  final String imageUrl;
  final String rating;
  final String year;
  final bool isSeries;
  final String? watchUrl; // For movies
  final List<Season> seasons; // For series
  final List<Episode> episodes; // For series (current loaded season)
  final List<Movie> related;
  final String? trailerId;
  final String? imdbRating;
  final String? ageRating;
  final List<String> genres;
  final List<String> countries;
  final List<String> languages;
  final List<CastMember> cast; // طاقم العمل
  final String? backdropUrl;
  final String? status;
  final String? seasonCount;
  final String? episodeCount;
  final ContentSource source;

  ContentDetails({
    required this.title,
    required this.description,
    required this.imageUrl,
    required this.rating,
    required this.year,
    required this.isSeries,
    this.watchUrl,
    this.seasons = const [],
    this.episodes = const [],
    this.related = const [],
    this.trailerId,
    this.imdbRating,
    this.ageRating,
    this.genres = const [],
    this.countries = const [],
    this.languages = const [],
    this.cast = const [],
    this.backdropUrl,
    this.status,
    this.seasonCount,
    this.episodeCount,
    this.source = ContentSource.faselPlus,
  });
}

/// Cast member for content details
class CastMember {
  final String realName;
  final String characterName;
  final String imageUrl;
  final String? profileUrl;

  CastMember({
    required this.realName,
    required this.characterName,
    required this.imageUrl,
    this.profileUrl,
  });
}

class Season {
  final String id; // value in option
  final String name;

  Season({required this.id, required this.name});
}

class Episode {
  final String title;
  final String watchUrl;
  final String? imageUrl;
  final String? duration;
  final int? seasonNumber;
  final int? episodeNumber;
  final ContentSource source;

  Episode({
    required this.title,
    required this.watchUrl,
    this.imageUrl,
    this.duration,
    this.seasonNumber,
    this.episodeNumber,
    this.source = ContentSource.faselPlus,
  });
}

/// Featured content for hero slider
class FeaturedContent {
  final String title;
  final String description;
  final String backdropUrl;
  final String? mobileBackdropUrl;
  final String? logoUrl;
  final String? tagline;
  final String? category;
  final String? year;
  final String? rating;
  final String? ageRating;
  final List<String> genres;
  final List<String> countries;
  final String contentUrl;
  final String? watchUrl;
  final String? watchSubtext;
  final String? watchButtonLabel;
  final String? contentType; // tv or movies
  final String? section;
  final ContentSource? source;

  FeaturedContent({
    required this.title,
    required this.description,
    required this.backdropUrl,
    this.mobileBackdropUrl,
    this.logoUrl,
    this.tagline,
    this.category,
    this.year,
    this.rating,
    this.ageRating,
    this.genres = const [],
    this.countries = const [],
    required this.contentUrl,
    this.watchUrl,
    this.watchSubtext,
    this.watchButtonLabel,
    this.contentType,
    this.section,
    this.source = ContentSource.faselPlus,
  });
}
