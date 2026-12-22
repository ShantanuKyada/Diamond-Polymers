import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/routing/routes.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/session_controller.dart';
import '../../dashboard/data/dashboard_repository.dart';
import '../data/notification_repository.dart';
import '../domain/app_notification.dart';
import '../../../core/widgets/responsive.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  Future<void> _markAllRead(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(notificationRepositoryProvider).markAllRead();
      ref.invalidate(notificationsProvider);
      ref.invalidate(adminDashboardProvider);
    } on AppException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  /// The screen a notification is about. "Low stock" is only useful if it
  /// leads to the stock. Null for an operator, who has none of these screens.
  static AppRoute? _about(AppNotification item, {required bool admin}) {
    if (!admin) return null;
    return switch (item.category) {
      NotificationCategory.stockLow => AppRoute.adminInventory,
      NotificationCategory.dispatch => AppRoute.adminDispatch,
      NotificationCategory.production => AppRoute.adminProduction,
      NotificationCategory.wastage => AppRoute.adminWastage,
      NotificationCategory.system => null,
    };
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    AppNotification item,
    AppRoute? about,
  ) async {
    if (about != null) context.goNamed(about.name);
    if (item.isRead) return;

    // Taken first: opening the screen above disposes this one, and with it the
    // ref. A failure here only leaves the row marked unread.
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await container.read(notificationRepositoryProvider).markRead(item.id);
      container.invalidate(notificationsProvider);
      container.invalidate(adminDashboardProvider);
    } on AppException catch (error) {
      if (about == null && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admin = ref.watch(currentUserProvider)?.isAdmin ?? false;
    final snapshot = ref.watch(notificationsProvider);
    final hasUnread =
        snapshot.value?.any((n) => !n.isRead) ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (hasUnread)
            TextButton(
              onPressed: () => _markAllRead(context, ref),
              child: const Text('Mark all read'),
            ),
        ],
      ),
      body: PageBody(child: RefreshIndicator(
        onRefresh: () async => ref.refresh(notificationsProvider.future),
        child: AsyncView<List<AppNotification>>(
          value: snapshot,
          onRetry: () => ref.invalidate(notificationsProvider),
          builder: (context, items) {
            if (items.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 120),
                  EmptyView(
                    message: 'No notifications yet.',
                    icon: Icons.notifications_none_rounded,
                  ),
                ],
              );
            }

            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final item = items[index];
                final about = _about(item, admin: admin);
                return _NotificationTile(
                  notification: item,
                  opens: about != null,
                  onTap: item.isRead && about == null
                      ? null
                      : () => _open(context, ref, item, about),
                );
              },
            );
          },
        ),
      )),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    required this.notification,
    required this.opens,
    this.onTap,
  });

  final AppNotification notification;

  /// Whether tapping leads to another screen, rather than only marking read.
  final bool opens;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unread = !notification.isRead;

    return ListTile(
      onTap: onTap,
      tileColor: unread
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.18)
          : null,
      leading: CircleAvatar(
        backgroundColor: notification.category.color.withValues(alpha: 0.15),
        child: Icon(
          notification.category.icon,
          color: notification.category.color,
          size: 20,
        ),
      ),
      title: Text(
        notification.title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 2),
          Text(notification.message),
          const SizedBox(height: 4),
          Text(
            Fmt.dateTime(notification.createdAt),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
      isThreeLine: true,
      trailing: unread
          ? Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
              ),
            )
          : null,
    );
  }
}
