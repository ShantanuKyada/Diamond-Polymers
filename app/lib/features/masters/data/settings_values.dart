import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import 'masters_repository.dart';

/// Values the factory configures for itself, read from `app_settings`.
///
/// Nothing that an owner might want to change belongs in a string literal in a
/// widget. These providers give every screen one place to ask, with a sensible
/// fallback so a setting that has never been saved cannot blank out a label.
///
/// Row level security lets any signed-in user read `app_settings`, so operator
/// screens can use these too; only an administrator can change them.

/// Every setting as a map, loaded once and shared.
final settingsMapProvider = Provider<Map<String, String>>((ref) {
  final rows = ref.watch(settingsProvider).value;
  if (rows == null) return const {};
  return {for (final row in rows) row.key: row.value};
});

/// A setting by key, or [fallback] when it is missing or blank.
String settingOr(Ref ref, String key, String fallback) {
  final value = ref.watch(settingsMapProvider)[key]?.trim();
  return (value == null || value.isEmpty) ? fallback : value;
}

/// The factory's name, shown in the app bar and on reports.
///
/// Falls back to the build-time value, which is what the sign-in screen uses —
/// settings cannot be read until somebody is signed in.
final factoryNameProvider = Provider<String>(
  (ref) => settingOr(ref, 'factory_name', AppConfig.factoryName),
);

/// The unit production wastage is measured in (A7).
final wastageUnitProvider = Provider<String>(
  (ref) => settingOr(ref, 'production_wastage_unit', 'kg'),
);

/// The currency payroll figures are shown in.
final currencySymbolProvider = Provider<String>(
  (ref) => settingOr(ref, 'currency_symbol', '₹'),
);

/// Whether a run has to name the material batch it came from (A37).
///
/// The database refuses it otherwise (DP012), so the form asks before the
/// operator has filled everything in rather than after.
final productionRequiresBatchProvider = Provider<bool>(
  (ref) => settingOr(ref, 'production_requires_batch', 'true') == 'true',
);

/// How many days back an entry may be dated (A46).
///
/// The date picker offers this window; the database enforces it, so the two
/// have to read the same setting rather than each carrying its own 30.
final entryBackdatingDaysProvider = Provider<int>((ref) {
  final raw = settingOr(ref, 'entry_backdating_days', '30');
  final parsed = int.tryParse(raw);
  // A value the factory has typed badly should not leave somebody unable to
  // date anything. Fall back to the documented default rather than to zero.
  return (parsed == null || parsed < 0) ? 30 : parsed;
});

/// Fetches the settings again, together with every value read out of them.
///
/// The values are named as well as their source because they are read by
/// screens, not by each other: refreshing the source alone left them to find
/// out while a screen was being drawn.
void invalidateSettings(WidgetRef ref) {
  ref
    ..invalidate(settingsProvider)
    ..invalidate(settingsMapProvider)
    ..invalidate(factoryNameProvider)
    ..invalidate(wastageUnitProvider)
    ..invalidate(currencySymbolProvider)
    ..invalidate(productionRequiresBatchProvider)
    ..invalidate(entryBackdatingDaysProvider);
}
