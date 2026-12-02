import 'package:flutter_test/flutter_test.dart';
import 'package:tic_tac_toe_infinity/domain/domain.dart';
import 'package:tic_tac_toe_infinity/ui/widgets/strike_effect.dart';

import 'app_harness.dart';

final Finder _hammer = find.text(StrikeEffect.hammer);
final Finder _sword = find.text(StrikeEffect.sword);

void main() {
  testWidgets('a hammer smashes in the human X, then goes away', (
    tester,
  ) async {
    final ai = await pumpApp(tester);
    await tester.openGame();
    ai.hold = true;

    await tester.tap(cell(1, 1));
    await tester.pump();
    expect(_hammer, findsOneWidget);
    expect(_sword, findsNothing);
    // The mark exists from the start; it pops in at the impact.
    expect(xAt(1, 1), findsOneWidget);

    await tester.pump(StrikeEffect.duration + const Duration(milliseconds: 50));
    await tester.pump();
    expect(_hammer, findsNothing);
    expect(xAt(1, 1), findsOneWidget);
  });

  testWidgets('a sword slashes in the computer O', (tester) async {
    final ai = await pumpApp(tester);
    await tester.openGame();
    ai.script.add(const Position(0, 0));

    await tester.tap(cell(1, 1));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(oAt(0, 0), findsOneWidget);
    expect(_sword, findsOneWidget);

    await tester.pumpAndSettle();
    expect(_sword, findsNothing);
    expect(_hammer, findsNothing);
  });

  testWidgets('only the newest mark plays the effect', (tester) async {
    final ai = await pumpApp(tester);
    await tester.openGame();
    ai.script.add(const Position(0, 0));
    await tester.tapCells(const [Position(1, 1)]);
    // The computer waits, so only the human's new X is the latest move.
    ai.hold = true;

    await tester.tap(cell(2, 2));
    await tester.pump();
    expect(_hammer, findsOneWidget);
    expect(_sword, findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('no effect with reduce motion on', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final ai = await pumpApp(tester);
    await tester.openGame();
    ai.hold = true;

    await tester.tap(cell(1, 1));
    await tester.pump();
    expect(_hammer, findsNothing);
    expect(xAt(1, 1), findsOneWidget);
  });

  testWidgets('taps still work while an effect is playing', (tester) async {
    final ai = await pumpApp(tester);
    await tester.openGame();
    ai.script.addAll(const [Position(0, 0), Position(0, 1)]);

    await tester.tap(cell(1, 1));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    // Straight away, while the sword is still slashing.
    await tester.tap(cell(2, 2));
    await tester.pump();
    expect(xAt(2, 2), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
