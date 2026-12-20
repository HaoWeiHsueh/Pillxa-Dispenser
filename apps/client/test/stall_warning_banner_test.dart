import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillxai_client/screens/stall_warning_banner.dart';

void main() {
  testWidgets('Dismiss only current notices without modifying protection', (
    tester,
  ) async {
    const a = {'id': 'a', 'motor': 2, 'awaiting_sync': true};
    const b = {'id': 'b', 'motor': 3, 'unverified': true};
    Future<void> render(List<dynamic> notices) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: StallWarningBanner(notices: notices)),
      ),
    );
    await render([a, b]);
    expect(find.textContaining('2、3 号'), findsOneWidget);
    await tester.tap(find.byTooltip('隐藏本次提示'));
    await tester.pump();
    expect(find.byIcon(Icons.close), findsNothing);
    await render([
      {...a},
      {...b},
    ]);
    expect(find.textContaining('堵转保护'), findsNothing);
    await render([
      a,
      {...b, 'id': 'new'},
    ]);
    expect(find.textContaining('3 号'), findsOneWidget);
    expect(find.textContaining('2、3'), findsNothing);
    await render([]);
    await render([a]);
    expect(find.textContaining('2 号'), findsOneWidget);
  });
}
