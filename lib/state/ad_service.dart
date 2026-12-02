import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'google_ad_service.dart';

/// Rewarded ads and UMP privacy consent. Ads are always optional and never
/// essential: when consent is not granted or no ad is loaded (offline, an
/// error, no fill), every call returns at once and the game carries on.
abstract class AdService {
  /// Runs UMP consent checks and, when permitted, initializes the ads SDK and
  /// preloads a rewarded ad. Safe to call more than once.
  Future<void> initialize();

  /// Whether a rewarded ad is loaded and can be shown right now.
  ValueListenable<bool> get rewardedReady;

  /// Whether UMP requires a Privacy Options entry point in Settings > Legal.
  ValueListenable<bool> get privacyOptionsRequired;

  /// Shows a rewarded ad if one is loaded. Completes when it is closed, with
  /// true only if the player earned the reward via the SDK reward callback.
  Future<bool> showRewarded();

  /// Opens the UMP Privacy Options form and refreshes consent state.
  Future<void> showPrivacyOptions();

  void dispose();
}

/// Tests override this with a fake.
final adServiceProvider = Provider<AdService>((ref) {
  final service = GoogleAdService();
  ref.onDispose(service.dispose);
  return service;
});
