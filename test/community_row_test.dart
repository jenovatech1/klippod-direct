import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/home/project_pages.dart';

void main() {
  testWidgets('Tutorial and community CTA share 10:2 on narrow screens', (
    tester,
  ) async {
    final url = Uri.parse(communityChatUrl);
    expect(url.host, 'wa.me');
    expect(url.path, '/6285190890556');
    expect(
      url.queryParameters['text'],
      'Halo, mau join group komunitas Klippod',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SizedBox(width: 280, child: TutorialCommunityRow()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final actions = find.descendant(
      of: find.byType(TutorialCommunityRow),
      matching: find.byType(InkWell),
    );
    expect(actions, findsNWidgets(2));
    expect(
      tester.getSize(actions.first).width,
      closeTo(tester.getSize(actions.last).width * 5, .1),
    );
    expect(
      tester.getSize(actions.first).height,
      tester.getSize(actions.last).height,
    );
    expect(tester.takeException(), isNull);
  });
}
