import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:script_app/core/router/route_paths.dart';
import 'package:script_app/core/theme/app_theme.dart';
import 'package:script_app/features/copyright/pages/copyright_home_page.dart';

void main() {
  testWidgets('copyright actions fill three columns and open their pages',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    const actions = {
      '版权申请': RoutePath.copyrightForm,
      '申请列表': RoutePath.copyrightApplicationList,
      '版权证书': RoutePath.copyrightCertificateList,
      '版权交割': RoutePath.copyrightDeliveryList,
    };
    final router = GoRouter(initialLocation: RoutePath.copyrightHome, routes: [
      GoRoute(
        path: RoutePath.copyrightHome,
        builder: (_, __) => const CopyrightHomePage(),
      ),
      for (final action in actions.entries)
        GoRoute(
          path: action.value,
          builder: (_, __) => Scaffold(body: Text('打开${action.key}')),
        ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(routerConfig: router, theme: AppTheme.light),
      ),
    );
    await tester.pumpAndSettle();

    final centers = actions.keys
        .map((label) => tester.getCenter(find.text(label)))
        .toList();
    expect(centers[1].dy, centers[0].dy);
    expect(centers[2].dy, centers[0].dy);
    expect(centers[1].dx, greaterThan(centers[0].dx));
    expect(centers[2].dx, greaterThan(centers[1].dx));
    expect(centers[3].dx, closeTo(centers[0].dx, 0.5));
    expect(centers[3].dy, greaterThan(centers[0].dy));
    expect(
      tester.getTopLeft(find.text('版权保护说明')).dy,
      greaterThan(centers[3].dy),
    );

    for (final label in actions.keys) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('打开$label'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
    }
  });
}
