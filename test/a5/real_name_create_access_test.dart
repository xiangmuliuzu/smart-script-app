import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:script_app/core/constants/app_constants.dart';
import 'package:script_app/core/providers/app_providers.dart';
import 'package:script_app/core/providers/auth_providers.dart';
import 'package:script_app/core/router/route_paths.dart';
import 'package:script_app/core/storage/secure_token_storage.dart';
import 'package:script_app/features/auth/data/auth_repository.dart';
import 'package:script_app/features/create/create_page.dart';
import 'package:script_app/features/create/data/author_work_providers.dart';
import 'package:script_app/features/user_center/data/paged_data.dart';
import 'package:script_app/models/user.dart';

class _Repository implements AuthRepository {
  _Repository(this.user);
  final User user;
  @override
  Future<User> me() async => user;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RealNamePlaceholder extends StatelessWidget {
  const _RealNamePlaceholder();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('实名认证页'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> containerFor(User user, VoidCallback onWorks) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final secure = InMemoryTokenSecureStorage();
    await secure.write(AppConstants.kAccessToken, 'fixture-access');
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      secureTokenStorageProvider.overrideWithValue(secure),
      authRepositoryProvider.overrideWithValue(_Repository(user)),
      myWorksPageProvider.overrideWith((ref, query) async {
        onWorks();
        expect(query.page, 1);
        expect(query.pageSize, 12);
        return const PagedData(total: 0, list: []);
      }),
    ]);
    container.read(authControllerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    addTearDown(container.dispose);
    expect(container.read(authControllerProvider).isAuthenticated, isTrue);
    return container;
  }

  // 创作准入只看实名：账号类型（普通用户/创作者）不再赋予创作权限。
  for (final type in [UserType.user, UserType.creator]) {
    testWidgets('$type 未实名不能加载或新建作品，并引导实名认证', (tester) async {
      var requests = 0;
      final container = await tester.runAsync(() => containerFor(
          User(userId: 1, userType: type), () => requests++));
      final router = GoRouter(initialLocation: RoutePath.create, routes: [
        GoRoute(path: RoutePath.create, builder: (_, __) => const CreatePage()),
        GoRoute(path: RoutePath.realName, builder: (_, __) => const _RealNamePlaceholder()),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container!, child: MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      expect(find.text('请先完成实名认证后创作'), findsOneWidget);
      expect(find.text('新建'), findsNothing);
      expect(requests, 0);
      await tester.tap(find.text('去实名认证'));
      await tester.pumpAndSettle();
      expect(find.text('实名认证页'), findsOneWidget);
    });
  }

  testWidgets('实名通过的普通账号可以加载并新建作品', (tester) async {
    var requests = 0;
    final container = await tester.runAsync(() => containerFor(
        const User(
            userId: 1, userType: UserType.user, realNameStatus: 'APPROVED'),
        () => requests++));
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container!, child: const MaterialApp(home: CreatePage())));
    await tester.pumpAndSettle();
    expect(find.text('新建'), findsOneWidget);
    expect(find.text('请先完成实名认证后创作'), findsNothing);
    expect(requests, 1);
  });
}
