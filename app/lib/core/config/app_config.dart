/// Environment configuration (§56).
///
/// Credentials are supplied at build time and never committed:
///
/// ```
/// flutter run --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
///             --dart-define=SUPABASE_ANON_KEY=eyJhbGciOi...
/// ```
///
/// Only the publishable anon key belongs here. A service-role key would hand
/// every user of the APK full database access, so it must never be defined.
class AppConfig {
  const AppConfig._();

  static final String supabaseUrl =
      projectAddress(const String.fromEnvironment('SUPABASE_URL'));

  static final String supabaseAnonKey =
      const String.fromEnvironment('SUPABASE_ANON_KEY')
          .replaceAll(RegExp(r'\s'), '');

  /// The project's own address, whatever was copied along with it (A54).
  ///
  /// Supabase shows the address with `/rest/v1/` on the end in one place and
  /// without it in another. Used as pasted, the longer one sends every sign-in
  /// to a page that does not exist.
  static String projectAddress(String pasted) {
    final text = pasted.replaceAll(RegExp(r'\s'), '');
    if (text.isEmpty) return text;
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    final isWeb = uri != null && (uri.isScheme('https') || uri.isScheme('http'));
    return isWeb && uri.host.isNotEmpty ? uri.origin : text;
  }

  /// Shown before anyone signs in, and the fallback for the `factory_name`
  /// setting afterwards. Set it at build time for a different factory:
  /// `--dart-define=FACTORY_NAME=Acme Pipes`.
  static const String factoryName =
      String.fromEnvironment('FACTORY_NAME', defaultValue: 'Diamond Polymers');

  static const String environment =
      String.fromEnvironment('APP_ENV', defaultValue: 'development');

  /// Which build this is, so a screenshot of a problem says so (A59). GitHub
  /// numbers its builds; one made anywhere else is "dev".
  static const String version =
      String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

  /// Runs the whole UI against in-memory data, with no backend at all:
  ///
  /// ```
  /// flutter run --dart-define=DEMO_MODE=true
  /// ```
  ///
  /// For showing the app to somebody before a Supabase project exists. Every
  /// screen is labelled so demo figures can never be mistaken for real ones,
  /// and nothing entered in this mode is saved anywhere.
  static const bool demoMode =
      bool.fromEnvironment('DEMO_MODE', defaultValue: false);

  /// False until both values are supplied. The app shows an explicit
  /// configuration screen rather than crashing on a null client (§65: never
  /// pretend something works).
  ///
  /// Demo mode counts as configured because it genuinely has a data source —
  /// just not a remote one.
  static bool get isConfigured =>
      demoMode || (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty);

  static bool get isProduction => environment == 'production';
}
