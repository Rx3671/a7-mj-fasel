import 'package:flutter/material.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/features/details/details_page.dart';

class RelatedGrid extends StatelessWidget {
  final List<Movie> related;
  final FaselService service;
  final UserProfile? profile;

  const RelatedGrid({
    super.key,
    required this.related,
    required this.service,
    this.profile,
  });

  @override
  Widget build(BuildContext context) {
    if (related.isEmpty) {
      return const Text(
        'No related content.',
        style: TextStyle(color: Colors.white54),
      );
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(top: context.dp(16.0)),
      child: PosterGridSection(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        items: related.map((movie) {
          return PosterGridItem(
            imageUrl: movie.imageUrl,
            landscapeArtwork: movie.source == ContentSource.shooflive,
            title: '',
            subtitle: null,
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => ContentDetailsPage(
                    service: service,
                    movie: movie,
                    profile: profile,
                  ),
                ),
              );
            },
          );
        }).toList(),
      ),
    );
  }
}

class RelatedHorizontalList extends StatelessWidget {
  final List<Movie> related;
  final FaselService service;
  final UserProfile profile;

  const RelatedHorizontalList({
    super.key,
    required this.related,
    required this.service,
    required this.profile,
  });

  @override
  Widget build(BuildContext context) {
    if (related.isEmpty) return const SizedBox.shrink();

    // Same size as every other poster row. The related strip used its own small
    // 120/130 cards, which looked shrunken next to the rest of the app.
    final landscapeOnly = related.every(
      (movie) => movie.source == ContentSource.shooflive,
    );
    final cardWidth =
        AppSizes.posterWidth(context) * (landscapeOnly ? 1.6 : 1.0);
    final listHeight = landscapeOnly
        ? cardWidth / PosterCard.landscapeAspectRatio
        : AppSizes.posterHeight(context);

    return SizedBox(
      height: listHeight,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: related.length,
        separatorBuilder: (context, index) =>
            SizedBox(width: context.posterRowSpacing),
        itemBuilder: (context, index) {
          final movie = related[index];
          final shooflive = movie.source == ContentSource.shooflive;
          final width = shooflive
              ? AppSizes.posterWidth(context) * 1.6
              : AppSizes.posterWidth(context);
          final height = shooflive
              ? width / PosterCard.landscapeAspectRatio
              : listHeight;
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              height: height,
              child: SharedMovieCard(
                movie: movie,
                service: service,
                profile: profile,
                customWidth: width,
                customHeight: height,
              ),
            ),
          );
        },
      ),
    );
  }
}
