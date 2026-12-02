import 'package:flutter/foundation.dart';

/// Every AdMob ID the app uses, in one place.
///
/// The app ID is repeated in android/app/src/main/AndroidManifest.xml.
/// Release builds automatically select the production rewarded ad unit ID;
/// debug and profile builds use Google's official test rewarded ad unit ID.
abstract final class AdConfig {
  static const String androidAppId = 'ca-app-pub-3595638351926751~9960768301';

  static const String productionRewardedUnitId =
      'ca-app-pub-3595638351926751/4658033832';

  static const String testRewardedUnitId =
      'ca-app-pub-3940256099942544/5224354917';

  /// Selects the rewarded ad unit ID for the active build mode:
  /// production in release builds, Google's official test ID otherwise.
  static String get rewardedUnitId =>
      rewardedUnitIdFor(isRelease: kReleaseMode);

  /// Pure helper for selecting the rewarded ad unit ID from build mode.
  static String rewardedUnitIdFor({required bool isRelease}) =>
      isRelease ? productionRewardedUnitId : testRewardedUnitId;

  /// How long to wait before trying again after an ad failed to load, for
  /// example while the phone is offline.
  static const Duration retryDelay = Duration(seconds: 30);
}
