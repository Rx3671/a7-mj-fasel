import 'package:flutter/material.dart';

/// Shared route observer, passed to MaterialApp and used by RouteAware pages.
///
/// A single instance is what lets the details page learn — via [RouteAware]
/// `didPushNext` — that the player (or its waiting screen) was pushed on top of
/// it, so it can stop and dispose the backdrop trailer the moment navigation
/// happens, regardless of which button caused it.
final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();
