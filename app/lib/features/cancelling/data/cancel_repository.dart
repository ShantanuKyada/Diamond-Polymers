import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/error/app_exception.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../auth/presentation/session_controller.dart';
import '../domain/cancellation.dart';

/// Cancelling a saved entry (A52).
///
/// `cancel_entry()` marks the entry and puts its stock back in one
/// transaction, and refuses when the stock is no longer there to put back.
/// Cancelling the same entry twice changes nothing, so a retry after a lost
/// reply needs no reference of its own.
class CancelRepository {
  const CancelRepository(this._client);

  final SupabaseClient _client;

  Future<void> cancel(EntryKind kind, String id, String reason) async {
    try {
      await _client.rpc<Map<String, dynamic>>(
        'cancel_entry',
        params: {'p_kind': kind.wire, 'p_id': id, 'p_reason': reason},
      );
    } catch (error, stack) {
      throw ErrorMapper.map(error, stack);
    }
  }
}

final cancelRepositoryProvider = Provider<CancelRepository>((ref) {
  ref.watch(signedInIdProvider);
  return CancelRepository(ref.watch(supabaseClientProvider));
});
