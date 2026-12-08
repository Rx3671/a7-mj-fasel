import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/download_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'download lists and in-memory managers stay with their viewer',
    () async {
      SharedPreferences.setMockInitialValues({});
      AccountDataScope.resetForTest();
      await AccountDataScope.activate('downloads-a@example.com');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        AccountDataScope.key('fasel_downloads_v1'),
        jsonEncode([
          DownloadTask(
            id: '/a',
            title: 'A download',
            qualityLabel: '720p',
            downloadUrl: 'https://example.com/a.mp4',
            state: DownloadState.completed,
          ).toMap(),
        ]),
      );
      final a = DownloadManager();
      await a.init();
      expect(a.tasksList.single.title, 'A download');
      final pausing = DownloadManager.prepareForAccountChange();
      expect(
        identical(a, DownloadManager()),
        isTrue,
        reason: 'concurrent access must not create an unguarded second manager',
      );
      await pausing;
      await a.startDownload(
        id: '/blocked',
        title: 'Blocked',
        qualityLabel: '720p',
        downloadUrl: 'https://example.com/blocked.mp4',
      );
      expect(a.tasks.containsKey('/blocked'), isFalse);
      await AccountDataScope.activate('downloads-b@example.com');
      final b = DownloadManager();
      await b.init();
      expect(identical(a, b), isFalse);
      expect(b.tasksList, isEmpty);
      await DownloadManager.prepareForAccountChange();
      await AccountDataScope.activate('downloads-a@example.com');
      DownloadManager.resumeCurrentAccount();
      final restored = DownloadManager();
      await restored.init();
      expect(restored.tasksList.single.title, 'A download');
      await DownloadManager.clearCurrentAccountIndex();
      DownloadManager.resumeCurrentAccount();
      final recreated = DownloadManager();
      await recreated.init();
      expect(
        recreated.tasksList,
        isEmpty,
        reason: 'a recreated account must not inherit a deleted download index',
      );
      await DownloadManager.prepareForAccountChange();
      AccountDataScope.resetForTest();
    },
  );
}
