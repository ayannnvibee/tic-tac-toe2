import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tic_tac_toe_infinity/domain/domain.dart';
import 'package:tic_tac_toe_infinity/state/google_ad_service.dart';
import 'package:tic_tac_toe_infinity/state/state.dart';

import 'fake_ai.dart';

class _FakeRewardedAdHandle implements RewardedAdHandle {
  int showCalls = 0;
  int disposeCalls = 0;
  VoidCallback? _onEarnedReward;
  VoidCallback? _onDismissed;
  VoidCallback? _onFailedToShow;
  bool throwOnShow = false;

  @override
  Future<void> show({
    required VoidCallback onEarnedReward,
    required VoidCallback onDismissed,
    required VoidCallback onFailedToShow,
  }) async {
    showCalls++;
    if (throwOnShow) throw StateError('show failed');
    _onEarnedReward = onEarnedReward;
    _onDismissed = onDismissed;
    _onFailedToShow = onFailedToShow;
  }

  void earnReward() => _onEarnedReward?.call();

  void dismiss() => _onDismissed?.call();

  void failToShow() => _onFailedToShow?.call();

  @override
  void dispose() {
    disposeCalls++;
  }
}

class _FakeConsentAdapter implements ConsentAdapter {
  bool updateSuccess = true;
  bool canRequest = true;
  bool privacyRequired = false;

  int updateCalls = 0;
  int loadAndShowCalls = 0;
  int privacyFormCalls = 0;

  @override
  Future<bool> requestConsentInfoUpdate() async {
    updateCalls++;
    return updateSuccess;
  }

  @override
  Future<void> loadAndShowConsentFormIfRequired() async {
    loadAndShowCalls++;
  }

  @override
  Future<bool> canRequestAds() async => canRequest;

  @override
  Future<bool> isPrivacyOptionsRequired() async => privacyRequired;

  @override
  Future<void> showPrivacyOptionsForm() async {
    privacyFormCalls++;
  }
}

class _FakeAdsSdkAdapter implements AdsSdkAdapter {
  int initializeSdkCalls = 0;
  final List<String> loadedUnitIds = [];
  bool failNextLoad = false;
  bool throwOnInit = false;

  _FakeRewardedAdHandle? lastLoadedAd;
  final List<_FakeRewardedAdHandle> createdAds = [];

  @override
  Future<void> initializeSdk() async {
    initializeSdkCalls++;
    if (throwOnInit) throw StateError('init failed');
  }

  @override
  Future<void> loadRewardedAd({
    required String adUnitId,
    required void Function(RewardedAdHandle ad) onLoaded,
    required VoidCallback onFailed,
  }) async {
    loadedUnitIds.add(adUnitId);
    if (failNextLoad) {
      failNextLoad = false;
      onFailed();
      return;
    }
    final ad = _FakeRewardedAdHandle();
    lastLoadedAd = ad;
    createdAds.add(ad);
    onLoaded(ad);
  }
}

void main() {
  late FakeAi ai;
  late FakeAds ads;

  /// Loses a 3x3 round: the computer takes the middle row.
  Future<void> loseRound(ProviderContainer container) async {
    ai.script.addAll(computerWinReplies);
    await container.tapAll(computerWinTaps);
    expect(container.game.pendingResult, RoundStatus.computerWon);
  }

  group('AdConfig', () {
    test('uses production IDs in release and Google test IDs otherwise', () {
      expect(AdConfig.androidAppId, 'ca-app-pub-3595638351926751~9960768301');
      expect(
        AdConfig.rewardedUnitIdFor(isRelease: true),
        'ca-app-pub-3595638351926751/4658033832',
      );
      expect(
        AdConfig.rewardedUnitIdFor(isRelease: true),
        isNot(AdConfig.testRewardedUnitId),
      );
      expect(
        AdConfig.rewardedUnitIdFor(isRelease: false),
        'ca-app-pub-3940256099942544/5224354917',
      );
      expect(AdConfig.rewardedUnitId, AdConfig.testRewardedUnitId);
    });
  });

  group('rewarded-only gameplay', () {
    setUp(() {
      ai = FakeAi();
      ads = FakeAds(rewardedLoaded: true);
    });

    test('never shows automatic ads between finished rounds', () async {
      final container = createContainer(ai, ads: ads);
      for (var i = 0; i < 8; i++) {
        await loseRound(container);
        await container.controller.continueToNextRound();
        expect(container.game.pendingResult, isNull);
        expect(container.game.isShowingAd, isFalse);
      }
      expect(ads.rewardedShown, 0);
      expect(container.game.session.computerWins, 8);
    });

    test(
      'after a loss, undoes the last two moves and the round goes on',
      () async {
        final container = createContainer(ai, ads: ads);
        await loseRound(container);
        final roundId = container.game.roundId;

        await container.controller.watchAdToContinue();

        expect(ads.rewardedShown, 1);
        final round = container.round;
        expect(container.game.pendingResult, isNull);
        expect(round.status, RoundStatus.inProgress);
        expect(round.currentTurn, Player.human);
        expect(round.board.cellAt(const Position(0, 0)), Mark.x);
        expect(round.board.cellAt(const Position(0, 1)), Mark.x);
        expect(round.board.cellAt(const Position(1, 0)), Mark.o);
        expect(round.board.cellAt(const Position(1, 1)), Mark.o);
        // The human's last move and the computer's winning move are gone.
        expect(round.board.cellAt(const Position(2, 2)), Mark.empty);
        expect(round.board.cellAt(const Position(1, 2)), Mark.empty);
        // Same round, same level, scores untouched.
        expect(container.game.roundId, roundId);
        expect(container.game.session.boardSize, 3);
        expect(container.game.session.computerWins, 0);

        // The player can block this time and play on.
        ai.script.add(const Position(2, 0));
        await container.controller.onCellTapped(const Position(1, 2));
        expect(container.board.cellAt(const Position(1, 2)), Mark.x);
        expect(container.board.cellAt(const Position(2, 0)), Mark.o);
      },
    );

    test('after a draw, keeps the board size and both scores', () async {
      final container = createContainer(ai, ads: ads);
      ai.script.addAll(humanWinReplies);
      await container.tapAll(humanWinTaps);
      await container.controller.continueToNextRound();
      expect(container.game.session.boardSize, 4);

      // XXOO / OOXX / XXOO / OOXX: a full 4x4 board with no three in a row.
      ai.script.addAll(const [
        Position(0, 2),
        Position(0, 3),
        Position(1, 0),
        Position(1, 1),
        Position(2, 2),
        Position(2, 3),
        Position(3, 0),
        Position(3, 1),
      ]);
      await container.tapAll(const [
        Position(0, 0),
        Position(0, 1),
        Position(1, 2),
        Position(1, 3),
        Position(2, 0),
        Position(2, 1),
        Position(3, 2),
        Position(3, 3),
      ]);
      expect(container.game.pendingResult, RoundStatus.draw);

      await container.controller.watchAdToContinue();

      expect(container.game.pendingResult, isNull);
      expect(container.game.session.boardSize, 4);
      expect(container.game.session.humanWins, 1);
      expect(container.game.session.computerWins, 0);
      expect(container.board, Board.empty(4));
    });

    test('without the reward, nothing changes', () async {
      ads.earnReward = false;
      final container = createContainer(ai, ads: ads);
      await loseRound(container);

      await container.controller.watchAdToContinue();
      expect(ads.rewardedShown, 1);
      expect(container.game.pendingResult, RoundStatus.computerWon);
      expect(container.round.status, RoundStatus.computerWon);

      // The normal button still does the normal thing.
      await container.controller.continueToNextRound();
      expect(container.game.session.computerWins, 1);
      expect(container.board, Board.empty(3));
    });

    test('prevents duplicate ad requests and duplicate rewards', () async {
      final completer = Completer<bool>();
      ads.holdRewarded = completer;
      final container = createContainer(ai, ads: ads);
      await loseRound(container);

      final first = container.controller.watchAdToContinue();
      await Future<void>.delayed(Duration.zero);
      expect(container.game.isShowingAd, isTrue);

      // Tapping again while the ad is open must be ignored.
      await container.controller.watchAdToContinue();
      expect(ads.rewardedShown, 1);

      completer.complete(true);
      await first;

      expect(container.game.isShowingAd, isFalse);
      expect(container.game.pendingResult, isNull);

      // Calling again after the reward was already granted is ignored.
      await container.controller.watchAdToContinue();
      expect(ads.rewardedShown, 1);
    });

    test('with no rewarded ad loaded, nothing changes', () async {
      ads.rewardedReady.value = false;
      final container = createContainer(ai, ads: ads);
      await loseRound(container);

      await container.controller.watchAdToContinue();
      expect(ads.rewardedShown, 0);
      expect(container.game.pendingResult, RoundStatus.computerWon);
    });

    test('is not offered after a win', () async {
      final container = createContainer(ai, ads: ads);
      ai.script.addAll(humanWinReplies);
      await container.tapAll(humanWinTaps);

      expect(GameController.canContinueWithAd(RoundStatus.humanWon), isFalse);
      await container.controller.watchAdToContinue();
      expect(ads.rewardedShown, 0);
      expect(container.game.pendingResult, RoundStatus.humanWon);
    });
  });

  group('GoogleAdService UMP & rewarded lifecycle', () {
    late _FakeConsentAdapter consent;
    late _FakeAdsSdkAdapter sdk;

    setUp(() {
      consent = _FakeConsentAdapter();
      sdk = _FakeAdsSdkAdapter();
    });

    test(
      'blocks SDK initialization and ad loads when UMP denies ads',
      () async {
        consent.canRequest = false;
        final service = GoogleAdService(
          consentAdapter: consent,
          adsSdkAdapter: sdk,
        );
        addTearDown(service.dispose);

        await service.initialize();

        expect(consent.updateCalls, 1);
        expect(consent.loadAndShowCalls, 1);
        expect(sdk.initializeSdkCalls, 0);
        expect(sdk.loadedUnitIds, isEmpty);
        expect(service.rewardedReady.value, isFalse);
        expect(await service.showRewarded(), isFalse);
      },
    );

    test('handles UMP update failure offline without requesting ads', () async {
      consent.updateSuccess = false;
      consent.canRequest = false;
      final service = GoogleAdService(
        consentAdapter: consent,
        adsSdkAdapter: sdk,
      );
      addTearDown(service.dispose);

      await service.initialize();

      expect(consent.loadAndShowCalls, 0);
      expect(sdk.initializeSdkCalls, 0);
      expect(sdk.loadedUnitIds, isEmpty);
      expect(service.rewardedReady.value, isFalse);
    });

    test('preloads rewarded ad with provided unit ID after consent', () async {
      final service = GoogleAdService(
        consentAdapter: consent,
        adsSdkAdapter: sdk,
        rewardedUnitIdProvider: () =>
            AdConfig.rewardedUnitIdFor(isRelease: true),
      );
      addTearDown(service.dispose);

      // Concurrent initialize calls should deduplicate.
      await Future.wait([service.initialize(), service.initialize()]);

      expect(consent.updateCalls, 1);
      expect(sdk.initializeSdkCalls, 1);
      expect(sdk.loadedUnitIds, [AdConfig.productionRewardedUnitId]);
      expect(service.rewardedReady.value, isTrue);
    });

    test(
      'grants reward only when reward callback fires before dismiss',
      () async {
        final service = GoogleAdService(
          consentAdapter: consent,
          adsSdkAdapter: sdk,
        );
        addTearDown(service.dispose);
        await service.initialize();

        // Early dismissal: no reward callback -> false.
        final firstAd = sdk.lastLoadedAd!;
        final earlyResultFuture = service.showRewarded();
        await Future<void>.delayed(Duration.zero);
        expect(service.rewardedReady.value, isFalse);
        firstAd.dismiss();
        expect(await earlyResultFuture, isFalse);
        expect(firstAd.disposeCalls, 1);

        // Next ad preloaded automatically; earn reward + dismiss -> true.
        expect(sdk.loadedUnitIds.length, 2);
        expect(service.rewardedReady.value, isTrue);
        final secondAd = sdk.lastLoadedAd!;
        final earnedResultFuture = service.showRewarded();
        await Future<void>.delayed(Duration.zero);
        secondAd.earnReward();
        secondAd.dismiss();
        expect(await earnedResultFuture, isTrue);
      },
    );

    test(
      'prevents simultaneous rewarded ads and handles show failures',
      () async {
        final service = GoogleAdService(
          consentAdapter: consent,
          adsSdkAdapter: sdk,
        );
        addTearDown(service.dispose);
        await service.initialize();

        final ad = sdk.lastLoadedAd!;
        final firstShow = service.showRewarded();
        await Future<void>.delayed(Duration.zero);

        // Concurrent showRewarded while active must return false immediately.
        expect(await service.showRewarded(), isFalse);
        expect(ad.showCalls, 1);

        ad.failToShow();
        expect(await firstShow, isFalse);
        expect(ad.disposeCalls, 1);
        expect(sdk.loadedUnitIds.length, 2);
      },
    );

    test(
      'handles load failures gracefully and cancels retry on dispose',
      () async {
        sdk.failNextLoad = true;
        final service = GoogleAdService(
          consentAdapter: consent,
          adsSdkAdapter: sdk,
        );

        await service.initialize();
        expect(service.rewardedReady.value, isFalse);
        expect(await service.showRewarded(), isFalse);

        service.dispose();
      },
    );

    test(
      'updates privacy options and drops cached ad if consent revoked',
      () async {
        consent.privacyRequired = true;
        final service = GoogleAdService(
          consentAdapter: consent,
          adsSdkAdapter: sdk,
        );
        addTearDown(service.dispose);

        await service.initialize();
        expect(service.privacyOptionsRequired.value, isTrue);
        expect(service.rewardedReady.value, isTrue);
        final cachedAd = sdk.lastLoadedAd!;

        // User revokes consent in Privacy Options form.
        consent.canRequest = false;
        await service.showPrivacyOptions();

        expect(consent.privacyFormCalls, 1);
        expect(service.rewardedReady.value, isFalse);
        expect(cachedAd.disposeCalls, 1);
        expect(await service.showRewarded(), isFalse);

        // User re-enables consent later.
        consent.canRequest = true;
        await service.showPrivacyOptions();
        expect(service.rewardedReady.value, isTrue);
      },
    );
  });

  test('the music switch flips on its own, apart from sound', () {
    final container = createContainer(FakeAi());
    expect(container.game.musicEnabled, isTrue);
    container.controller.toggleMusic();
    expect(container.game.musicEnabled, isFalse);
    expect(container.game.soundEnabled, isTrue);
  });
}
