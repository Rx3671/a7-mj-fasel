import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/profile/watchlist_page.dart';
import 'package:fasel_plus/services/services.dart';

/// Opens "my list" (the local watchlist).
///
/// Shared by the series and films screens so both reach the same local list,
/// which stores the poster path and the series/movie link on this device.
Future<void> openMyList(
  BuildContext context, {
  required FaselService service,
  UserProfile? profile,
}) {
  return Navigator.push(
    context,
    CupertinoPageRoute(
      builder: (_) => WatchlistPage(service: service, profile: profile),
    ),
  );
}

/// AppBar button that opens [openMyList].
class MyListButton extends StatelessWidget {
  const MyListButton({super.key, required this.service, this.profile});

  final FaselService service;
  final UserProfile? profile;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'قائمتي',
      icon: const Icon(
        CupertinoIcons.bookmark,
        color: Colors.white,
        size: 22,
      ),
      onPressed: () => openMyList(
        context,
        service: service,
        profile: profile,
      ),
    );
  }
}
