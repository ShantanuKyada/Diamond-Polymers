import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;

import '../utils/clock.dart';
import '../../features/auth/data/auth_repository.dart';
import '../../features/auth/presentation/session_controller.dart';
import '../../features/dashboard/data/dashboard_repository.dart';
import '../../features/cancelling/data/cancel_repository.dart';
import '../../features/dispatch/data/dispatch_repository.dart';
import '../../features/inventory/data/inventory_repository.dart';
import '../../features/masters/data/masters_repository.dart';
import '../../features/mixture/data/mixture_repository.dart';
import '../../features/notifications/data/notification_repository.dart';
import '../../features/production/data/production_repository.dart';
import '../../features/staff/data/staff_repository.dart';
import '../../features/wastage/data/wastage_repository.dart';
import '../supabase/supabase_providers.dart';
import 'demo_operations.dart';
import 'demo_repositories.dart';
import 'demo_store.dart';

/// A [ProviderScope] with every repository swapped for its offline twin.
///
/// The seam is the repository layer, which is the whole reason the app has one
/// (§3): no screen, controller or router changes for demo mode, because none of
/// them ever knew where the data came from.
///
/// `authStateChangesProvider` is overridden too — it is the one provider outside
/// a repository that reaches for the Supabase client, and it would throw before
/// the first frame without a real one.
/// [signedInProfileId] names who the demo is acting as, which the payroll twins
/// read to decide what may be seen — the database does it with row level
/// security and the demo store has none, so somebody has to say. Left null, the
/// store behaves as nobody is signed in and the pay screens show nothing, which
/// is what the policies do without an `auth.uid()`.
///
/// Signing in through the demo login screen sets it. A test that renders one
/// screen on its own has not signed in, so it passes this instead.
///
/// [auth] replaces the demo sign-in, which accepts anybody, with one that can
/// refuse.
ProviderScope demoScope({
  required Widget child,
  String? signedInProfileId,
  DemoStore? store,
  bool withSampleData = false,
  DateTime Function()? clock,
  AuthRepository Function(DemoStore store)? auth,
}) {
  final demoStore = store ?? DemoStore(withSampleData: withSampleData);
  if (signedInProfileId != null) {
    demoStore.signedInProfileId = signedInProfileId;
  }
  return _scope(demoStore, child, clock: clock, auth: auth);
}

ProviderScope _scope(
  DemoStore store,
  Widget child, {
  DateTime Function()? clock,
  AuthRepository Function(DemoStore store)? auth,
}) {
  return ProviderScope(
    overrides: [
      if (clock != null) clockProvider.overrideWithValue(clock),
      authStateChangesProvider.overrideWith(
        (ref) => const Stream<AuthState>.empty(),
      ),
      authRepositoryProvider.overrideWith(
        (ref) => auth?.call(store) ?? DemoAuthRepository(store),
      ),
      dashboardRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoDashboardRepository(store);
        },
      ),
      inventoryRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoInventoryRepository(store);
        },
      ),
      mastersRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoMastersRepository(store);
        },
      ),
      mixtureRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoMixtureRepository(store);
        },
      ),
      notificationRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoNotificationRepository(store);
        },
      ),
      productionRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoProductionRepository(store);
        },
      ),
      cancelRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoCancelRepository(store);
        },
      ),
      dispatchRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoDispatchRepository(store);
        },
      ),
      wastageRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoWastageRepository(store);
        },
      ),
      staffRepositoryProvider.overrideWith(
        (ref) {
          ref.watch(signedInIdProvider);
          return DemoStaffRepository(store);
        },
      ),
    ],
    child: child,
  );
}
