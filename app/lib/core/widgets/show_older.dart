import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/history.dart';

/// The foot of a history list: loads older entries, and is not there when
/// there are none (A55).
class ShowOlder<T> extends ConsumerWidget {
  const ShowOlder({
    super.key,
    required this.value,
    required this.list,
    required this.reload,
  });

  final AsyncValue<History<T>> value;

  /// The key of [historySizeProvider] the list reads.
  final Object list;

  /// Fetches the list again. Refreshing keeps what is on screen; a list that
  /// watched its size would go blank and lose the reader's place.
  final VoidCallback reload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(value.value?.hasOlder ?? false)) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Center(
        child: OutlinedButton(
          onPressed: value.isLoading
              ? null
              : () {
                  ref.read(historySizeProvider(list).notifier).older();
                  reload();
                },
          child: Text(value.isLoading ? 'Loading…' : 'Show older'),
        ),
      ),
    );
  }
}
