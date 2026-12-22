import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/screens/runs/game_day_screen.dart';

import 'helpers.dart';

void main() {
  testWidgets('day leaders sort by W-L, points or assists, with no rebounds column', (tester) async {
    final store = await freshStore();
    StatLine line(int wins, int losses, int pts, int ast) => StatLine()
      ..wins = wins
      ..losses = losses
      ..pts = pts
      ..ast = ast
      ..reb = 9;
    final totals = {
      addPlayer(store, 'Winner').id: line(4, 0, 6, 1),
      addPlayer(store, 'Scorer').id: line(2, 2, 15, 0),
      addPlayer(store, 'Passer').id: line(3, 1, 4, 5),
      addPlayer(store, 'Unlucky').id: line(0, 4, 8, 2),
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: DayLeaderTable(totals: totals, store: store, onOpen: (_) {})),
      ),
    ));

    List<String> order() {
      final names = ['Winner', 'Scorer', 'Passer', 'Unlucky'];
      return names.toList()..sort((a, b) => tester.getTopLeft(find.text(a)).dy.compareTo(tester.getTopLeft(find.text(b)).dy));
    }

    expect(order(), ['Winner', 'Passer', 'Scorer', 'Unlucky'], reason: 'W-L by default');
    await tester.tap(find.text('PTS'));
    await tester.pump();
    expect(order(), ['Scorer', 'Unlucky', 'Winner', 'Passer']);
    await tester.tap(find.text('AST'));
    await tester.pump();
    expect(order(), ['Passer', 'Unlucky', 'Winner', 'Scorer']);
    await tester.tap(find.text('W-L'));
    await tester.pump();
    expect(order(), ['Winner', 'Passer', 'Scorer', 'Unlucky']);

    expect(find.text('REB'), findsNothing);
    expect(find.text('9'), findsNothing, reason: 'rebounds are not shown');
  });
}
