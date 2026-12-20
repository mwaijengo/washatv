import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:washa/app.dart';
import 'package:washa/models/app_update_status.dart';
import 'package:washa/models/channel.dart';
import 'package:washa/models/hero_slide.dart';
import 'package:washa/models/plan.dart';
import 'package:washa/models/promo_offer.dart';
import 'package:washa/screens/force_update_screen.dart';
import 'package:washa/screens/home_screen.dart';
import 'package:washa/screens/profile_screen.dart';
import 'package:washa/screens/radio_screen.dart';
import 'package:washa/screens/ratiba_screen.dart';
import 'package:washa/screens/settings_screen.dart';
import 'package:washa/screens/subscription_screen.dart';
import 'package:washa/theme/app_theme.dart';
import 'package:washa/widgets/bottom_nav.dart';
import 'package:washa/widgets/no_internet_modal.dart';
import 'package:washa/widgets/offer_popup_modal.dart';

void main() {
  testWidgets('main UI screens render cleanly on a 360x800 phone without overflow', (
    tester,
  ) async {
    final overflows = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final message = details.exceptionAsString();
      if (message.contains('overflowed')) overflows.add(details);
      previous?.call(details);
    };
    addTearDown(() => FlutterError.onError = previous);

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const channels = [
      Channel(
        id: 1,
        name: 'Channel Free',
        premium: false,
        imageUrl: '',
        live: true,
        category: 'Sports',
        streamAvailable: true,
      ),
      Channel(
        id: 2,
        name: 'Channel Pro',
        premium: true,
        imageUrl: '',
        live: true,
        category: 'Movies',
        streamAvailable: true,
      ),
    ];

    const slides = [
      HeroSlide(
        id: 'SL-1',
        title: 'Mechi Kubwa Leo',
        subtitle: 'Tazama moja kwa moja HD',
        imageUrl: '',
        premium: true,
        active: true,
        sortOrder: 0,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: HomeScreen(
                  carouselIndex: 0,
                  onCarouselDot: (_) {},
                  onOpenPlayer: (_) {},
                  onOpenSubscription: () {},
                  premium: false,
                  channels: channels,
                  slides: slides,
                  displayName: 'Mwaijengo',
                ),
              ),
              BottomNav(current: AppScreen.home, onTap: (_) {}),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('WASHA TV'), findsOneWidget);
    expect(find.text('Channel Free'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: ProfileScreen(
            premium: true,
            userName: 'Mwaijengo',
            deviceId: 'WTV-TEST-1234',
            endDate: DateTime.now().add(const Duration(days: 5)),
            planLabel: 'Gold',
            accessSource: 'payment',
            supportWhatsapp: '+255700000000',
            onOpenSubscription: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('PREMIUM IMETHIBITISHWA'), findsOneWidget);
    expect(find.text('Mipangilio'), findsOneWidget);
    await tester.tap(find.text('Mipangilio'));
    await tester.pump();
    expect(find.text('Hifadhi mipangilio'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: const Scaffold(
          body: RadioScreen(
            apiBaseUrl: 'http://127.0.0.1:1',
            premium: false,
            displayName: 'Mwaijengo',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Redio Tanzania'), findsOneWidget);
    expect(find.text('Clouds FM'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: const Scaffold(
          body: RatibaScreen(
            apiBaseUrl: 'http://127.0.0.1:1',
            premium: false,
            displayName: 'Mwaijengo',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Ratiba & Matokeo'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: Stack(
            children: [
              OfferPopupModal(
                offer: PromoOffer(
                  id: 'OFR-1',
                  title: 'Ofa ya Bure Masaa 24!',
                  description: 'Tazama channel zote bure leo.',
                  offerType: 'free_access',
                  originalPrice: 0,
                  offerPrice: 0,
                  discountPercent: 100,
                  durationValue: 24,
                  durationUnit: 'hours',
                  maxClaims: 100,
                  claimedCount: 15,
                  remainingClaims: 85,
                  expiresAt: DateTime.now().add(const Duration(hours: 12)),
                ),
                initialName: 'Mwaijengo',
                onClaimFree: (_) async =>
                    const ClaimOfferResult(ok: true, message: 'Imefanikiwa!'),
                onPayDiscount: (_, _, _) async {},
                onClose: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Ofa ya Bure Masaa 24!'), findsOneWidget);
    expect(find.text('Chukua Ofa Bure Sasa'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: SubscriptionScreen(
            plans: const [
              Plan(
                id: 'gold',
                name: 'Kifurushi cha Gold',
                price: 'Tsh 5,000',
                subtitle: 'Siku 30',
                days: 30,
              ),
            ],
            premium: true,
            selectedPlan: const Plan(
              id: 'gold',
              name: 'Kifurushi cha Gold',
              price: 'Tsh 5,000',
              subtitle: 'Siku 30',
              days: 30,
            ),
            endDate: DateTime.now().add(const Duration(days: 15)),
            planLabel: 'Kifurushi cha Gold',
            accessSource: 'payment',
            userName: 'Mwaijengo',
            onPlanChange: (_) {},
            onPay: (_, _) async {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.text('Unaweza ku-stream channels zote za premium hadi muda uishe.'),
      findsOneWidget,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: SettingsScreen(
            premium: false,
            onSaveAndRefresh: (_) async {},
            onUpdateData: (_) async {},
            onClearCaches: () async {},
            onCheckPayment: () async => 'ok',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Mipangilio'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: Stack(
            children: [
              NoInternetModal(onRetry: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Hakuna Internet'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: ForceUpdateScreen(
          status: const AppUpdateStatus(
            updateRequired: true,
            forceUpdateEnabled: true,
            minVersion: '1.0.20',
            latestVersion: '1.0.20',
            minBuild: 21,
            latestBuild: 21,
            playStoreUrl: 'https://play.google.com/store/apps/details?id=com.washatv',
            updateTitle: 'Sasisha WASHA TV',
            updateMessage: 'Toleo jipya linapatikana.',
            currentVersion: '1.0.19',
            currentBuild: 20,
          ),
          onRecheck: () async {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Sasisha WASHA TV'), findsOneWidget);
    expect(overflows, isEmpty);
  });
}
