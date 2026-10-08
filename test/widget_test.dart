import 'package:flutter_test/flutter_test.dart';

import 'package:se_nav_ar/app/app.dart';

void main() {
  testWidgets('SE-NAV V1 initial home smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const SeNavApp());

    await tester.pumpAndSettle();

    expect(find.text('SE-NAV'), findsOneWidget);

    expect(find.text('นำทางไปยังจุดหมาย'), findsOneWidget);
    expect(find.text('Navigation'), findsOneWidget);
    expect(find.text('เริ่มนำทาง'), findsOneWidget);
    expect(find.text('ใช้งานแบบ Guest'), findsNothing);
  });
}
