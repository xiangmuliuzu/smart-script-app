import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Short-TTL keepAlive caching helper for high-frequency, low-churn
/// `autoDispose` providers.
///
/// The TTL starts when the provider loses its last listener (`onCancel`), resets
/// if a listener returns before expiry (`onResume`), and is canceled immediately
/// on disposal or explicit `ref.invalidate(...)` (`onDispose`).
extension CacheForExtension on Ref {
  void cacheFor(Duration duration) {
    final link = keepAlive();
    Timer? timer;
    onCancel(() {
      timer?.cancel();
      timer = Timer(duration, link.close);
    });
    onResume(() {
      timer?.cancel();
      timer = null;
    });
    onDispose(() {
      timer?.cancel();
      timer = null;
    });
  }
}
