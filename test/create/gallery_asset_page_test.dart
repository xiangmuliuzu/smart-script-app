// 图库素材分页：兼容新 {total,list} 信封与旧数组载荷，翻页口径由 total 决定。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/features/create/data/blueprint_image_service.dart';

import '../support/scripted_api.dart';

Map<String, dynamic> _row(int id) => <String, dynamic>{
      'id': id,
      'name': '素材$id',
      'style': '2d',
      'views': <String, dynamic>{
        'front': '/profile/a$id.png',
        'side': '/profile/b$id.png',
        'back': '/profile/c$id.png',
      },
    };

BlueprintImageService _serviceWith(Object? data) {
  final api = ScriptedApi();
  api.handle('/gallery-assets', (RequestOptions options) => Envelope.ok(data));
  return BlueprintImageService(ApiClient(api.buildDio()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('图库分页载荷', () {
    test('新信封按 total 算页数', () async {
      final page = await _serviceWith(<String, dynamic>{
        'total': 14,
        'list': <Map<String, dynamic>>[_row(1), _row(2)],
      }).galleryAssets(page: 2, pageSize: 6);
      expect(page.total, 14);
      expect(page.list.length, 2);
      expect(page.pageCount, 3);
      expect(page.hasPrev, isTrue);
      expect(page.hasNext, isTrue);
      expect(page.list.first.threeViews, isNotNull);
    });

    test('旧数组载荷不卡翻页：total 退化为当页条数', () async {
      final page = await _serviceWith(<Map<String, dynamic>>[
        _row(1),
        _row(2),
        _row(3),
      ]).galleryAssets(page: 1, pageSize: 3);
      expect(page.list.length, 3);
      expect(page.total, 3);
      expect(page.pageCount, 1);
      expect(page.hasNext, isFalse);
    });

    test('筛选条件与页码一起下发，空白关键词不带', () async {
      final api = ScriptedApi();
      api.handle('/gallery-assets', (RequestOptions o) => Envelope.ok(const <dynamic>[]));
      await BlueprintImageService(ApiClient(api.buildDio())).galleryAssets(
        style: '2d',
        keyword: '  ',
        page: 3,
        pageSize: 6,
      );
      final query = api.requests.single.queryParameters;
      expect(query['style'], '2d');
      expect(query['page'], 3);
      expect(query['pageSize'], 6);
      expect(query.containsKey('keyword'), isFalse);
    });
  });
}
