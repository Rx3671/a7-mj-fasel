import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/features/details/person_page.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';

/// Widget to display cast members in a horizontal scrollable list
class CastSection extends StatelessWidget {
  final List<CastMember> cast;
  final FaselService service;

  const CastSection({super.key, required this.cast, required this.service});

  @override
  Widget build(BuildContext context) {
    if (cast.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'لا تتوفر معلومات عن طاقم العمل',
            style: TextStyle(color: Colors.white60, fontSize: 14),
          ),
        ),
      );
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final listHeight = screenWidth < 600 ? 175.0 : 220.0;

    return Column(
      children: [
        const SizedBox(height: 28), // Space between label and content
        SizedBox(
          height: listHeight,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemCount: cast.length,
            itemBuilder: (context, index) {
              final member = cast[index];
              return _buildCastCard(context, member);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCastCard(BuildContext context, CastMember member) {
    final screenWidth = MediaQuery.of(context).size.width;
    final cardWidth = screenWidth < 600 ? 90.0 : 125.0;
    final avatarSize = screenWidth < 600 ? 75.0 : 100.0;

    return GestureDetector(
      onTap: () {
        if (member.profileUrl != null) {
          Navigator.push(
            context,
            CupertinoPageRoute(
              builder: (_) => PersonPage(service: service, person: member),
            ),
          );
        }
      },
      child: Container(
        width: cardWidth,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Profile Image (Circular Avatar)
            Container(
              width: avatarSize,
              height: avatarSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.05),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.12),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipOval(
                child: member.imageUrl.isNotEmpty
                    ? AppCachedImage(
                        imageUrl: member.imageUrl,
                        fit: BoxFit.cover,
                        width: avatarSize,
                        height: avatarSize,
                      )
                    : Icon(
                        Icons.person,
                        color: Colors.white24,
                        size: avatarSize * 0.45,
                      ),
              ),
            ),
            const SizedBox(height: 8),
            // Real Name (Yellow)
            Text(
              member.realName,
              style: TextStyle(
                color: const Color(0xFFFFC107), // Yellow
                fontSize: screenWidth < 600 ? 10 : 12,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            // Character Name (Gray)
            if (member.characterName.isNotEmpty)
              Text(
                member.characterName,
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: screenWidth < 600 ? 9 : 11,
                  fontWeight: FontWeight.w400,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }
}
