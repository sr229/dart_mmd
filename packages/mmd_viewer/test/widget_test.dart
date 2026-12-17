import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mmd_viewer/main.dart';

void main() {
  testWidgets('MMD Studio Viewer renders shell and controls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MmdViewerApp());
    await tester.pump();

    expect(find.text('MMD Studio Viewer'), findsWidgets);
    expect(find.text('0/4 actors'), findsOneWidget);
    expect(find.byIcon(Icons.upload_file), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
  });
}
