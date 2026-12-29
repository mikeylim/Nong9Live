import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/cloud/cloud_service.dart';
import 'package:nong9live/cloud/home_tip.dart';
import 'package:nong9live/cloud/session.dart';
import 'package:nong9live/screens/auth/welcome_screen.dart';

void main() {
  group('usernames', () {
    const domain = CloudService.usernameDomain;

    test('a username maps to a hidden address; emails pass through', () {
      expect(CloudService.loginEmail(' Scorer '), 'scorer@$domain');
      expect(CloudService.loginEmail('mike_23'), 'mike_23@$domain');
      expect(CloudService.loginEmail('Mike@Example.com'), 'Mike@Example.com');
    });

    test('bad usernames are rejected with a readable message', () {
      for (final bad in ['ab', 'two words', 'way_too_long_for_a_username', '-dash', '']) {
        expect(() => CloudService.loginEmail(bad), throwsA(isA<CrewException>()), reason: bad);
      }
    });

    test('the username comes back out of the address', () {
      expect(CloudService.usernameOf('scorer@$domain'), 'scorer');
      expect(CloudService.usernameOf('mike@example.com'), isNull);
      expect(CloudService.usernameOf(null), isNull);
    });

    test('members list shows how each person signs in', () {
      CrewMember m({String? email, bool guest = false}) =>
          CrewMember(uid: 'u', name: 'X', email: email, role: CrewRole.member, guest: guest);
      expect(m(guest: true).loginLabel, 'Guest');
      expect(m(email: 'scorer@$domain').loginLabel, 'Username: scorer');
      expect(m(email: 'mike@example.com').loginLabel, 'mike@example.com');
    });
  });

  test('the invite link asks to join only once: an iPhone icon opens it every time', () {
    final link = Uri.parse('https://nong9-live.web.app/?join=abc234#/');
    expect(Session.inviteIn(link), 'ABC234');
    expect(Session.inviteIn(link, joinedWith: 'ABC234'), isNull);
    expect(Session.inviteIn(link, joinedWith: 'XYZ789'), 'ABC234', reason: 'an invite to another crew');
    expect(Session.inviteIn(Uri.parse('https://nong9-live.web.app/')), isNull);
    expect(Session.inviteIn(Uri.parse('https://nong9-live.web.app/?join=')), isNull);
  });

  group('welcome screen', () {
    Future<Session> pump(WidgetTester tester, {String? code, HomeTip? tip}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);
      final session = Session(CloudService.disabled())..pendingJoinCode = code;
      await tester.pumpWidget(MaterialApp(home: WelcomeScreen(session: session, homeTip: tip)));
      return session;
    }

    testWidgets('an invite link leads with "just your name"', (tester) async {
      await pump(tester, code: 'ABC234');
      expect(find.text("You've been invited to a crew!"), findsOneWidget);
      expect(find.text('INVITE CODE'), findsNothing); // the link already has it
      await tester.tap(find.text('Join crew'));
      await tester.pump();
      expect(find.text('Type your name so your crew knows who joined.'), findsOneWidget);
      expect(find.text('Sign in with username or email'), findsOneWidget);
    });

    testWidgets('iPhones are told to add the icon before joining', (tester) async {
      await pump(tester, code: 'ABC234', tip: HomeTip.addToHome);
      expect(find.text('On an iPhone? Do this first'), findsOneWidget);
      expect(find.textContaining('lines icon at the left of the address bar'), findsOneWidget);
      expect(find.textContaining('tap Add to Home Screen'), findsOneWidget);
      expect(find.text('Join crew'), findsOneWidget);
      await pump(tester, code: 'ABC234', tip: HomeTip.openInSafari);
      await tester.pump();
      expect(find.textContaining('Open this page in Safari'), findsOneWidget);
    });

    testWidgets('nobody else sees the iPhone steps', (tester) async {
      await pump(tester, code: 'ABC234');
      expect(find.text('On an iPhone? Do this first'), findsNothing);
      expect([HomeTip.parse(''), HomeTip.parse(null), HomeTip.parse('addToHome')], [null, null, HomeTip.addToHome]);
    });

    testWidgets('without a link: sign in first, guest join one tap away', (tester) async {
      await pump(tester);
      expect(find.text("You've been invited to a crew!"), findsNothing);
      await tester.tap(find.text('Got an invite code? Join as a guest'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Your name'), 'Kev');
      await tester.enterText(find.widgetWithText(TextField, 'INVITE CODE'), 'ab2');
      await tester.tap(find.text('Join crew'));
      await tester.pump();
      expect(find.text('Invite codes are 6 characters.'), findsOneWidget);

      await tester.tap(find.text('Sign in with username or email'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Username or email'), findsOneWidget);
      await tester.tap(find.text('Create an account'));
      await tester.pump();
      expect(find.textContaining('A username like jay23 is fine'), findsOneWidget);
    });
  });
}
