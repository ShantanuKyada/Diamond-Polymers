import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/presentation/session_controller.dart';
import '../../features/cancelling/data/cancel_repository.dart';
import '../../features/dashboard/data/dashboard_repository.dart';
import '../../features/dispatch/data/dispatch_repository.dart';
import '../../features/inventory/data/inventory_repository.dart';
import '../../features/masters/data/masters_repository.dart';
import '../../features/masters/data/settings_values.dart';
import '../../features/mixture/data/mixture_repository.dart';
import '../../features/notifications/data/notification_repository.dart';
import '../../features/production/data/production_repository.dart';
import '../../features/reports/data/report_data.dart';
import '../../features/staff/data/staff_repository.dart';
import '../../features/wastage/data/wastage_repository.dart';

/// Makes everything the app holds follow whoever is signed in.
///
/// Every list is read through a repository, and every repository belongs to the
/// signed-in person ([signedInIdProvider]). Subscribing here, for as long as
/// the app runs, is what makes that change reach the lists the moment somebody
/// signs in or out. With nothing subscribed on the login screen it was noticed
/// only while the next person's home screen was already being drawn, which
/// Flutter does not allow.
///
/// Call from the root widget's build.
void followSignedInPerson(WidgetRef ref) {
  ref
    ..listen(cancelRepositoryProvider, (_, _) {})
    ..listen(dashboardRepositoryProvider, (_, _) {})
    ..listen(dispatchRepositoryProvider, (_, _) {})
    ..listen(inventoryRepositoryProvider, (_, _) {})
    ..listen(mastersRepositoryProvider, (_, _) => invalidateSettings(ref))
    ..listen(mixtureRepositoryProvider, (_, _) {})
    ..listen(notificationRepositoryProvider, (_, _) {})
    ..listen(productionRepositoryProvider, (_, _) {})
    ..listen(staffRepositoryProvider, (_, _) {})
    ..listen(wastageRepositoryProvider, (_, _) {});
}

/// Everything on screen, fetched again: at midnight, and when the app comes
/// back after a while in somebody's pocket.
///
/// Refreshed rather than cleared, so a screen keeps showing what it had until
/// the new figures arrive and a half-filled form is not disturbed.
void refreshAllData(WidgetRef ref) {
  invalidateMasters(ref);
  invalidateSettings(ref);
  invalidateStock(ref);
  invalidatePayroll(ref);
  ref
    ..invalidate(employeeTypesProvider)
    ..invalidate(operatorMachinesProvider)
    ..invalidate(adminDashboardProvider)
    ..invalidate(operatorDashboardProvider)
    ..invalidate(notificationsProvider)
    ..invalidate(machineBatchesProvider)
    ..invalidate(materialEntriesProvider)
    ..invalidate(productionRecordsProvider)
    ..invalidate(reportProvider)
    ..invalidate(myProductionProvider)
    ..invalidate(dispatchesProvider)
    ..invalidate(wastageEntriesProvider)
    ..invalidate(attendanceProvider)
    ..invalidate(monthlyAttendanceProvider)
    ..invalidate(monthlyAttendanceForProvider)
    ..invalidate(myAttendanceProvider)
    ..invalidate(myPayslipsProvider)
    ..invalidate(myAdvanceProvider);
}

/// The lists a recorded batch or run changes, whoever recorded it.
///
/// One list for both forms. The production form used to go on saying there was
/// no material after a batch had been recorded in the next tab, because the
/// material form did not know that screen had a copy.
void refreshAfterEntry(WidgetRef ref) {
  invalidateStock(ref);
  ref
    ..invalidate(machineBatchesProvider)
    ..invalidate(materialEntriesProvider)
    ..invalidate(adminDashboardProvider)
    ..invalidate(operatorDashboardProvider)
    ..invalidate(productionRecordsProvider)
    ..invalidate(reportProvider)
    ..invalidate(myProductionProvider)
    ..invalidate(notificationsProvider);
}

/// The lists a cancelled entry changes: those above, and the two it may have
/// been cancelled from (A52).
void refreshAfterCancel(WidgetRef ref) {
  refreshAfterEntry(ref);
  ref
    ..invalidate(dispatchesProvider)
    ..invalidate(wastageEntriesProvider);
}
