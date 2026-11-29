/// WebOS Platform Service
/// Handles communication with WebOS Luna Service via JS interop
/// Falls back to direct HTTP when not running on WebOS
library;

// Stub for cross-platform safety
// The original implementation using 'dart:js' prevents the app from running on Windows.
// If WebOS support is needed, it must serve via conditional imports.

/// Check if running on WebOS
bool get isWebOS => false;

/// Call WebOS Luna Service
Future<Map<String, dynamic>> callWebOSService(
  String method,
  Map<String, dynamic> params,
) async {
  throw UnsupportedError('WebOS service only available on web platform');
}

/// WebOS-aware service wrapper
class WebOSService {
  static final WebOSService _instance = WebOSService._internal();
  factory WebOSService() => _instance;
  WebOSService._internal();

  Future<Map<String, dynamic>> login(String email, String password) async {
    return {'success': false, 'error': 'Not running on WebOS'};
  }

  Future<Map<String, dynamic>> logout() async {
    return {'success': false, 'error': 'Not running on WebOS'};
  }

  Future<List<dynamic>> fetchProfiles() async {
    return [];
  }

  Future<bool> selectProfile(String uuid) async {
    return false;
  }

  Future<Map<String, dynamic>> fetchHomeData() async {
    return {};
  }

  Future<List<dynamic>> fetchSectionContent(String requestKey) async {
    return [];
  }

  Future<Map<String, dynamic>> fetchDetails(String url) async {
    return {};
  }

  Future<List<dynamic>> search(
    String query, {
    String type = 'all',
    int page = 1,
  }) async {
    return [];
  }
}
