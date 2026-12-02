import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_config.dart';
import 'ad_service.dart';

/// Abstracts a loaded rewarded ad so [GoogleAdService] can be unit tested
/// without platform channels.
abstract class RewardedAdHandle {
  Future<void> show({
    required VoidCallback onEarnedReward,
    required VoidCallback onDismissed,
    required VoidCallback onFailedToShow,
  });

  void dispose();
}

/// Abstracts UMP consent operations so [GoogleAdService] can be tested with
/// deterministic consent states.
abstract class ConsentAdapter {
  Future<bool> requestConsentInfoUpdate();
  Future<void> loadAndShowConsentFormIfRequired();
  Future<bool> canRequestAds();
  Future<bool> isPrivacyOptionsRequired();
  Future<void> showPrivacyOptionsForm();
}

/// Abstracts Google Mobile Ads SDK initialization and rewarded ad loading.
abstract class AdsSdkAdapter {
  Future<void> initializeSdk();
  Future<void> loadRewardedAd({
    required String adUnitId,
    required void Function(RewardedAdHandle ad) onLoaded,
    required VoidCallback onFailed,
  });
}

class _GoogleRewardedAdHandle implements RewardedAdHandle {
  _GoogleRewardedAdHandle(this._ad);

  final RewardedAd _ad;

  @override
  Future<void> show({
    required VoidCallback onEarnedReward,
    required VoidCallback onDismissed,
    required VoidCallback onFailedToShow,
  }) {
    _ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (_) => onDismissed(),
      onAdFailedToShowFullScreenContent: (_, _) => onFailedToShow(),
    );
    return _ad.show(onUserEarnedReward: (_, _) => onEarnedReward());
  }

  @override
  void dispose() => _ad.dispose();
}

class _GoogleConsentAdapter implements ConsentAdapter {
  const _GoogleConsentAdapter();

  @override
  Future<bool> requestConsentInfoUpdate() {
    final completer = Completer<bool>();
    try {
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () {
          if (!completer.isCompleted) completer.complete(true);
        },
        (_) {
          if (!completer.isCompleted) completer.complete(false);
        },
      );
    } catch (_) {
      if (!completer.isCompleted) completer.complete(false);
    }
    return completer.future;
  }

  @override
  Future<void> loadAndShowConsentFormIfRequired() async {
    try {
      await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
    } catch (_) {
      // Consent form errors are handled via canRequestAds().
    }
  }

  @override
  Future<bool> canRequestAds() async {
    try {
      return await ConsentInformation.instance.canRequestAds();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isPrivacyOptionsRequired() async {
    try {
      final status = await ConsentInformation.instance
          .getPrivacyOptionsRequirementStatus();
      return status == PrivacyOptionsRequirementStatus.required;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> showPrivacyOptionsForm() async {
    try {
      await ConsentForm.showPrivacyOptionsForm((_) {});
    } catch (_) {
      // Ignore form presentation errors so settings never crash.
    }
  }
}

class _GoogleAdsSdkAdapter implements AdsSdkAdapter {
  const _GoogleAdsSdkAdapter();

  @override
  Future<void> initializeSdk() => MobileAds.instance.initialize();

  @override
  Future<void> loadRewardedAd({
    required String adUnitId,
    required void Function(RewardedAdHandle ad) onLoaded,
    required VoidCallback onFailed,
  }) async {
    var settled = false;
    try {
      await RewardedAd.load(
        adUnitId: adUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            if (settled) {
              ad.dispose();
              return;
            }
            settled = true;
            onLoaded(_GoogleRewardedAdHandle(ad));
          },
          onAdFailedToLoad: (_) {
            if (settled) return;
            settled = true;
            onFailed();
          },
        ),
      );
    } catch (_) {
      if (settled) return;
      settled = true;
      onFailed();
    }
  }
}

/// [AdService] backed by Google Mobile Ads and Google UMP.
///
/// Only rewarded ads are used. UMP consent is checked before initializing the
/// Mobile Ads SDK or requesting any ad. One rewarded ad is kept preloaded when
/// consent permits; after an ad is shown the next one is loaded straight away,
/// and failed loads retry after [AdConfig.retryDelay]. Every failure is
/// swallowed so the game never waits on ads or consent.
class GoogleAdService implements AdService {
  GoogleAdService({
    ConsentAdapter? consentAdapter,
    AdsSdkAdapter? adsSdkAdapter,
    String Function()? rewardedUnitIdProvider,
  }) : _consent = consentAdapter ?? const _GoogleConsentAdapter(),
       _ads = adsSdkAdapter ?? const _GoogleAdsSdkAdapter(),
       _rewardedUnitIdProvider =
           rewardedUnitIdProvider ?? (() => AdConfig.rewardedUnitId);

  final ConsentAdapter _consent;
  final AdsSdkAdapter _ads;
  final String Function() _rewardedUnitIdProvider;

  final ValueNotifier<bool> _rewardedReady = ValueNotifier(false);
  final ValueNotifier<bool> _privacyOptionsRequired = ValueNotifier(false);

  Future<void>? _initializing;
  bool _disposed = false;
  bool _canRequestAds = false;
  bool _sdkInitialized = false;
  bool _loadingRewarded = false;
  bool _showingRewarded = false;
  RewardedAdHandle? _rewarded;
  Timer? _retryTimer;
  Completer<bool>? _activeRewardedCompleter;

  @override
  ValueListenable<bool> get rewardedReady => _rewardedReady;

  @override
  ValueListenable<bool> get privacyOptionsRequired => _privacyOptionsRequired;

  @override
  Future<void> initialize() {
    if (_disposed) return Future<void>.value();
    return _initializing ??= _start();
  }

  Future<void> _start() async {
    final updated = await _consent.requestConsentInfoUpdate();
    if (_disposed) return;
    if (updated) {
      await _consent.loadAndShowConsentFormIfRequired();
      if (_disposed) return;
    }

    await _refreshConsentFlags();
    if (_disposed) return;

    if (!_canRequestAds) {
      // Allow a subsequent initialize() call if consent could not be resolved
      // (for example, when offline on first launch).
      _initializing = null;
      return;
    }

    await _ensureAdsReadyIfPermitted();
  }

  Future<void> _refreshConsentFlags() async {
    final privacyRequired = await _consent.isPrivacyOptionsRequired();
    final canRequest = await _consent.canRequestAds();
    if (_disposed) return;
    _privacyOptionsRequired.value = privacyRequired;
    _canRequestAds = canRequest;
  }

  Future<void> _ensureAdsReadyIfPermitted() async {
    if (_disposed || !_canRequestAds) return;
    if (!_sdkInitialized) {
      try {
        await _ads.initializeSdk();
        _sdkInitialized = true;
      } catch (_) {
        _initializing = null;
        return;
      }
    }
    _loadRewarded();
  }

  void _scheduleRetry() {
    if (_disposed || !_canRequestAds) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(AdConfig.retryDelay, () {
      _retryTimer = null;
      _loadRewarded();
    });
  }

  void _loadRewarded() {
    if (_disposed ||
        !_canRequestAds ||
        !_sdkInitialized ||
        _loadingRewarded ||
        _rewarded != null) {
      return;
    }
    _retryTimer?.cancel();
    _retryTimer = null;
    _loadingRewarded = true;

    var settled = false;
    unawaited(
      _ads.loadRewardedAd(
        adUnitId: _rewardedUnitIdProvider(),
        onLoaded: (ad) {
          if (settled) {
            ad.dispose();
            return;
          }
          settled = true;
          _loadingRewarded = false;
          if (_disposed || !_canRequestAds) {
            ad.dispose();
            return;
          }
          _rewarded = ad;
          _rewardedReady.value = true;
        },
        onFailed: () {
          if (settled) return;
          settled = true;
          _loadingRewarded = false;
          if (_disposed) return;
          _rewardedReady.value = false;
          _scheduleRetry();
        },
      ),
    );
  }

  @override
  Future<bool> showRewarded() async {
    if (_disposed || _showingRewarded || !_canRequestAds) {
      return false;
    }
    final ad = _rewarded;
    if (ad == null) {
      _loadRewarded();
      return false;
    }
    _rewarded = null;
    _rewardedReady.value = false;
    _showingRewarded = true;

    var earned = false;
    var finished = false;
    final closed = Completer<bool>();
    _activeRewardedCompleter = closed;

    void finish(bool granted) {
      if (finished) return;
      finished = true;
      if (identical(_activeRewardedCompleter, closed)) {
        _activeRewardedCompleter = null;
      }
      _showingRewarded = false;
      ad.dispose();
      if (!closed.isCompleted) closed.complete(granted);
      if (!_disposed && _canRequestAds) {
        _loadRewarded();
      }
    }

    try {
      await ad.show(
        onEarnedReward: () => earned = true,
        onDismissed: () => finish(earned),
        onFailedToShow: () => finish(false),
      );
    } catch (_) {
      finish(false);
    }
    return closed.future;
  }

  @override
  Future<void> showPrivacyOptions() async {
    if (_disposed) return;
    await _consent.showPrivacyOptionsForm();
    if (_disposed) return;
    await _refreshConsentFlags();
    if (_disposed) return;

    if (_canRequestAds) {
      await _ensureAdsReadyIfPermitted();
    } else {
      _retryTimer?.cancel();
      _retryTimer = null;
      _rewarded?.dispose();
      _rewarded = null;
      _rewardedReady.value = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _rewarded?.dispose();
    _rewarded = null;
    _showingRewarded = false;
    final pending = _activeRewardedCompleter;
    _activeRewardedCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(false);
    }
    _rewardedReady.dispose();
    _privacyOptionsRequired.dispose();
  }
}
