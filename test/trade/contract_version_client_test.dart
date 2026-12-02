import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/features/trade/data/contract_repository.dart';
import 'package:script_app/features/trade/data/trade_models.dart';

import '../support/scripted_api.dart';

Map<String, String?> _formFields(RequestOptions options) {
  final data = options.data;
  expect(data, isA<FormData>(), reason: 'multipart 请求体应为 FormData');
  return {for (final e in (data as FormData).fields) e.key: e.value};
}

Map<String, dynamic> _jsonBody(RequestOptions options) {
  final data = options.data;
  if (data is String) return jsonDecode(data) as Map<String, dynamic>;
  return Map<String, dynamic>.from(data as Map);
}

void main() {
  group('合同写路径携带 expectedVersion（if-match / 所见非所签防护）', () {
    test('签署提交带上签署人所见内容版本', () async {
      final api = ScriptedApi();
      api.handle('/contracts/7/sign',
          (_) => Envelope.ok({'contractId': 7, 'status': 'partial_signed'}));
      final repo = ContractRepository(ApiClient(api.buildDio()));

      await repo.signContract(
        7,
        signatureImage: Uint8List.fromList([1, 2, 3]),
        expectedVersion: 4,
      );

      final fields = _formFields(api.requests.single);
      expect(fields['expectedVersion'], '4');
      final form = api.requests.single.data as FormData;
      expect(form.files.any((e) => e.key == 'signatureImage'), isTrue);
    });

    test('未传版本时不携带 expectedVersion 字段', () async {
      final api = ScriptedApi();
      api.handle('/contracts/7/sign',
          (_) => Envelope.ok({'contractId': 7, 'status': 'partial_signed'}));
      final repo = ContractRepository(ApiClient(api.buildDio()));

      await repo.signContract(7, signatureImage: Uint8List.fromList([1]));

      expect(_formFields(api.requests.single).containsKey('expectedVersion'),
          isFalse);
    });

    test('编辑条款 body 携带 expectedVersion', () async {
      final api = ScriptedApi();
      api.handle('/contracts/7/content',
          (_) => Envelope.ok({'contractId': 7, 'status': 'pending'}));
      final repo = ContractRepository(ApiClient(api.buildDio()));

      await repo.updateContractContent(7,
          templateId: 'TPL_COPYRIGHT_TRANSFER',
          clausesText: '第一条 修改后',
          expectedVersion: 2);

      expect(_jsonBody(api.requests.single)['expectedVersion'], '2');
    });

    test('上传 PDF multipart 携带 expectedVersion', () async {
      final api = ScriptedApi();
      api.handle('/contracts/7/source-pdf',
          (_) => Envelope.ok({'contractId': 7, 'sourceType': 'uploaded'}));
      final repo = ContractRepository(ApiClient(api.buildDio()));

      await repo.uploadContractSourcePdf(7, Uint8List.fromList([0x25, 0x50]),
          expectedVersion: 9);

      expect(_formFields(api.requests.single)['expectedVersion'], '9');
    });

    test('切回模板 body 携带 expectedVersion', () async {
      final api = ScriptedApi();
      api.handle('/contracts/7/source-pdf/off',
          (_) => Envelope.ok({'contractId': 7, 'sourceType': 'template'}));
      final repo = ContractRepository(ApiClient(api.buildDio()));

      await repo.switchContractToTemplate(7,
          templateId: 'TPL_COPYRIGHT_LICENSE', expectedVersion: 5);

      final body = _jsonBody(api.requests.single);
      expect(body['templateId'], 'TPL_COPYRIGHT_LICENSE');
      expect(body['expectedVersion'], '5');
    });

    test('ContractDetail 解析 contentVersion', () {
      final detail = ContractDetail.fromJson({
        'contractId': 7,
        'status': 'pending',
        'contentVersion': 3,
      });
      expect(detail.contentVersion, 3);
      expect(ContractDetail.fromJson({'contractId': 8}).contentVersion, isNull);
    });
  });
}
