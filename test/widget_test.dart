import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:tabu/main.dart';

void main() {
  testWidgets('exibe os controles principais', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const TabuApp());

    expect(find.text('TABU'), findsOneWidget);
    expect(find.text('Temperatura'), findsOneWidget);
    expect(find.text('Umidade'), findsOneWidget);
    expect(find.text('DESLIGADA'), findsOneWidget);
    expect(find.text('LIGAR'), findsOneWidget);
  });
}
