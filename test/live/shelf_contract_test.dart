// 书架只展示购买或授权所得的作品。用随机注册账号核对身份、授权和进度校验。
// 不做 skip：后端不可达或缺失 LIVE_SMS_CODE 时立即失败（评审标准 §7）。
//
// 运行：LIVE_SMS_CODE=123456 flutter test test/live/shelf_contract_test.dart
//
// 环境变量：
//   LIVE_BASE_URL  默认 http://192.168.100.3:1100/api/v1（开发服务入口）
//   LIVE_SMS_CODE  测试环境 Mock 短信验证码（与后端 APP_SMS_MOCK_CODE 一致）
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/core/network/api_exception.dart';
import 'package:script_app/core/providers/app_providers.dart';
import 'package:script_app/core/storage/secure_token_storage.dart';
import 'package:script_app/core/storage/token_storage.dart';
import 'package:script_app/features/bookstore/data/content_repository.dart';

final String kBase =
    Platform.environment['LIVE_BASE_URL'] ?? 'http://192.168.100.3:1100/api/v1';
final String kSmsCode = Platform.environment['LIVE_SMS_CODE'] ?? '';

/// 无 Token 的裸 Dio 仓库：用于验证未登录被拒（401）。
ContentRepository _guestRepo() {
  final dio = Dio(BaseOptions(
    baseUrl: kBase,
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 10),
  ));
  return ContentRepository(ApiClient(dio));
}

String _randPhone() {
  final n = DateTime.now().microsecondsSinceEpoch % 100000000;
  return '138${n.toString().padLeft(8, '0')}';
}

/// 注册随机账号并返回已注入 Bearer 的仓库（会话已写入本地存储供拦截器使用）。
Future<ContentRepository> _loggedInRepo() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final storage = TokenStorage(InMemoryTokenSecureStorage(), prefs);
  final graph = AuthNetworkGraph.create(storage);
  graph.apiClient.dio.options.baseUrl = kBase;

  final phone = _randPhone();
  await graph.repository.sendSms(phone: phone, scene: 'REGISTER');
  final session = await graph.repository.register(
    phone: phone,
    code: kSmsCode,
    password: 'LiveCheck!2026',
    deviceId: 'live-shelf',
  );
  await storage.saveSession(
    token: session.token,

    user: session.user.toJson(),
  );
  return ContentRepository(graph.apiClient);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // flutter_test 会把 HttpClient 替换为「一律 400」的 mock，真实联调必须还原。
    HttpOverrides.global = null;
    if (kSmsCode.isEmpty) {
      fail('缺少 LIVE_SMS_CODE：真实联调不接受内置凭据，也不允许跳过。'
          '示例：LIVE_SMS_CODE=123456 flutter test test/live');
    }
    final probe = Dio(BaseOptions(baseUrl: kBase, connectTimeout: const Duration(seconds: 5)));
    try {
      await probe.get('/content/works');
    } catch (e) {
      fail('后端不可达（$kBase）：请先启动后端。底层错误：$e');
    }
  });

  test('新账号书架为空，未购买的作品没有授权', () async {
    final repo = await _loggedInRepo();
    final initial = await repo.shelf();
    expect(initial.total, 0);
    expect(initial.list, isEmpty);
    expect(initial.identity.authenticated, isTrue);
    expect(initial.identity.guest, isFalse);
    final works = await repo.pageWorks(pageNum: 1, pageSize: 1);
    expect(works.list, isNotEmpty);
    final workId = works.list.first.workId;
    expect(await repo.isWorkAuthorized(workId), isFalse);
    await expectLater(
      repo.saveShelfProgress(workId, 0),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 400)),
    );
    expect((await repo.shelf()).list, isEmpty);
  });

  test('书架：未登录（无 Token）被拒', () async {
    final guest = _guestRepo();
    await expectLater(
      guest.shelf(pageNum: 1, pageSize: 10),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 401)),
    );
    await expectLater(
      guest.isWorkAuthorized(1),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 401)),
    );
    await expectLater(
      guest.saveShelfProgress(1, 1),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 401)),
    );
  });
}