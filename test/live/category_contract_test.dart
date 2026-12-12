// 游客可读的分类导航和标签接口，校验频道及标签的标识和名称。
// 运行：flutter test test/live/category_contract_test.dart
//
// 环境变量：
//   LIVE_BASE_URL  默认 http://192.168.100.3:1100/api/v1（开发服务入口）
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/features/bookstore/data/content_repository.dart';

final String kBase =
    Platform.environment['LIVE_BASE_URL'] ?? 'http://192.168.100.3:1100/api/v1';

/// 无 Token 的裸 Dio 仓库：分类/标签是公开接口，必须允许游客读取。
ContentRepository _guestRepo() {
  final dio = Dio(BaseOptions(
    baseUrl: kBase,
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 10),
  ));
  return ContentRepository(ApiClient(dio));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // flutter_test 会把 HttpClient 替换为「一律 400」的 mock，真实联调必须还原。
    HttpOverrides.global = null;

    final probe =
        Dio(BaseOptions(baseUrl: kBase, connectTimeout: const Duration(seconds: 5)));
    try {
      await probe.get('/content/categories/nav');
    } catch (e) {
      fail('后端不可达（$kBase）：请先启动后端。底层错误：$e');
    }
  });

  test('分类导航：游客可读，频道标识及名称有效', () async {
    final nav = await _guestRepo().categoryNav();
    for (final item in nav.channels) {
      expect(item.channelId, greaterThan(0));
      expect(item.channelName, isNotEmpty);
    }
  });

  test('标签列表：游客可读，元素含 tagId/tagName', () async {
    final tags = await _guestRepo().listTags();

    for (final item in tags) {
      expect(item.tagId, greaterThan(0), reason: '标签 ID 必须为正整数');
      expect(item.tagName, isNotEmpty, reason: '标签名称不应为空');
    }
  });
}