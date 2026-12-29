import 'dart:async';

enum HiddenWebViewCommandStatus { success, rejected, timeout, failed }

class HiddenWebViewCommandResult<T> {
  const HiddenWebViewCommandResult({
    required this.status,
    this.value,
    this.error,
    this.stackTrace,
  });

  final HiddenWebViewCommandStatus status;
  final T? value;
  final Object? error;
  final StackTrace? stackTrace;
}

/// Runs one native navigation command with a bound and a typed rejection rule.
/// A never-completing platform call therefore cannot be mistaken for a rejected
/// navigation or an empty page.
/// Whether [uri] is a real web document URL rather than a browser-internal
/// error URL such as `chrome-error://chromewebdata/`.
bool isHttpOrHttpsUri(Uri? uri) =>
    uri != null &&
    uri.host.isNotEmpty &&
    (uri.scheme.toLowerCase() == 'http' || uri.scheme.toLowerCase() == 'https');

Future<HiddenWebViewCommandResult<T>> runHiddenWebViewCommand<T>({
  required Future<T> Function() command,
  required Duration timeout,
  bool Function(T value)? isRejected,
}) async {
  try {
    final value = await command().timeout(timeout);
    if (isRejected?.call(value) ?? false) {
      return HiddenWebViewCommandResult<T>(
        status: HiddenWebViewCommandStatus.rejected,
        value: value,
      );
    }
    return HiddenWebViewCommandResult<T>(
      status: HiddenWebViewCommandStatus.success,
      value: value,
    );
  } on TimeoutException catch (error, stackTrace) {
    return HiddenWebViewCommandResult<T>(
      status: HiddenWebViewCommandStatus.timeout,
      error: error,
      stackTrace: stackTrace,
    );
  } catch (error, stackTrace) {
    return HiddenWebViewCommandResult<T>(
      status: HiddenWebViewCommandStatus.failed,
      error: error,
      stackTrace: stackTrace,
    );
  }
}
