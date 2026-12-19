import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillxai_client/data/backend_connection.dart';
import 'package:pillxai_client/main.dart';
import 'package:pillxai_client/models/dose_rules.dart';

void main() {
  testWidgets('正式入口在没有会话时显示登录表单', (tester) async {
    await tester.pumpWidget(PillxaiApp(backend: BackendConnection()));
    await tester.pumpAndSettle();
    expect(find.text('欢迎回来'), findsOneWidget);
    expect(find.byType(EditableText), findsNWidgets(2));
  });

  testWidgets('演示账号登录后打开摆药工作区', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const PillxaiApp(demo: true));
    await tester.pumpAndSettle();
    final fields = find.byType(EditableText);
    await tester.enterText(fields.first, 'admin');
    await tester.enterText(fields.last, 'admin123');
    await tester.tap(find.text('登录').last);
    await tester.pumpAndSettle();
    expect(find.text('处方管理'), findsWidgets);
    expect(find.text('摆药'), findsWidgets);
  });

  test('处方表单保留半片精度，校验整数和禁用的睡前格', () {
    expect(parseDoseInput(' '), 0);
    expect(parseDoseInput('abc'), isNull);
    final half = parseDoseInput('0.5');
    expect(
      validateDose(half, slot: 0, half: true, bedtimeEnabled: false),
      isNull,
    );
    expect(
      validateDose(half, slot: 0, half: false, bedtimeEnabled: false),
      isNotNull,
    );
    expect(
      validateDose(half, slot: 3, half: true, bedtimeEnabled: false),
      isNotNull,
    );
    expect(validateDailyDose([0, 0, 0]), isNotNull);
  });
}
