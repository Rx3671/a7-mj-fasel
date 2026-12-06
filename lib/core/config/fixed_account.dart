/// The invisible transport account that bridges the app to faselplus.ac.
///
/// Nothing here is user-facing. Content requests need a real permitted session,
/// so this account is signed in silently on every launch, its cookie session is
/// kept and re-verified, and its `Badr` profile stays selected.
///
/// Fully separate from the local account the user creates and signs in with
/// (`local_account_store.dart`): that one owns the app gate and the displayed
/// name, this one only carries the traffic.
///
/// Keep these values here only — swapping the transport account, or moving it
/// to a private server later, touches nothing else.
class FixedAccount {
  const FixedAccount._();

  /// Transport account e-mail.
  static const String email = String.fromEnvironment('FASEL_ACCOUNT_EMAIL');

  /// Transport account password, supplied at build time with --dart-define.
  static const String password = String.fromEnvironment('FASEL_ACCOUNT_PASSWORD');

  /// Profile kept active on the transport account. Matched case-insensitively
  /// and by prefix, so `badr`, `Badr` and `Badr Profile` all resolve to it.
  static const String profileName = 'Badr';
}
