import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:necxa_flutter/widgets/campaign_ui_kit.dart';

void main() {
  testWidgets('UploadChevronTopBar renders both segments and handles taps', (
    tester,
  ) async {
    var backTapped = 0;
    var actionTapped = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: SizedBox(
            width: 390,
            child: UploadChevronTopBar(
              title: 'Select Objective',
              onBack: () => backTapped++,
              actionLabel: 'Configure Setup',
              onAction: () => actionTapped++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Select Objective'), findsOneWidget);
    expect(find.text('Configure Setup'), findsOneWidget);

    await tester.tap(find.text('Select Objective'));
    await tester.pump();
    expect(backTapped, 1);

    await tester.tap(find.text('Configure Setup'));
    await tester.pump();
    expect(actionTapped, 1);
  });

  testWidgets('UploadChevronTopBar renders single segment when action is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: SizedBox(
            width: 390,
            child: UploadChevronTopBar(
              title: 'Upload Portal',
              onBack: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Upload Portal'), findsOneWidget);
    expect(find.text('Configure Setup'), findsNothing);
  });
}
