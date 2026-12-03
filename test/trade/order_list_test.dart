import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/features/trade/data/trade_models.dart';
import 'package:script_app/features/trade/data/trade_providers.dart';
import 'package:script_app/features/trade/data/trade_repository.dart';
import 'package:script_app/features/trade/pages/order_list_page.dart';
import 'package:script_app/features/user_center/data/paged_data.dart';

void main() {
  testWidgets('orders load ten at a time and stop at the final page',
      (tester) async {
    final secondPage = Completer<PagedData<Order>>();
    final repository = _OrderRepository(
      (query) async => query.pageNum == 2
          ? await secondPage.future
          : _page(query.pageNum, total: 23),
    );
    await _openOrders(tester, repository);
    expect(repository.requests, [_query()]);

    final scroll = _orderScroll(tester);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    scroll.jumpTo(scroll.position.maxScrollExtent - 20);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(repository.requests, [_query(), _query(pageNum: 2)]);

    secondPage.complete(_page(2, total: 23));
    await tester.pumpAndSettle();
    expect(find.text('买方订单 11'), findsOneWidget);
    await _scrollToEnd(tester);
    expect(repository.requests, [
      _query(),
      _query(pageNum: 2),
      _query(pageNum: 3),
    ]);
    await _scrollToEnd(tester);
    expect(find.text('买方订单 23'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
    expect(repository.requests.length, 3);

    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(repository.requests.last, _query());
    expect(find.text('买方订单 1'), findsOneWidget);
  });

  testWidgets('retry loads the same page and keeps existing orders',
      (tester) async {
    var failedOnce = false;
    final repository = _OrderRepository((query) async {
      if (query.pageNum == 2 && !failedOnce) {
        failedOnce = true;
        throw StateError('暂时无法加载订单');
      }
      return _page(query.pageNum, total: 12);
    });
    await _openOrders(tester, repository);
    await _scrollToEnd(tester);
    expect(find.text('买方订单 10'), findsOneWidget);
    await tester.tap(find.text('加载更多失败，点击重试'));
    await tester.pumpAndSettle();
    await _scrollToEnd(tester);

    expect(repository.requests, [
      _query(),
      _query(pageNum: 2),
      _query(pageNum: 2),
    ]);
    expect(find.text('买方订单 12'), findsOneWidget);
  });

  testWidgets('switching role and status discards a previous next page',
      (tester) async {
    final oldPage = Completer<PagedData<Order>>();
    final repository = _OrderRepository((query) async {
      if (query.role == 'buyer' && query.pageNum == 2) return oldPage.future;
      return _page(
        query.pageNum,
        total: query.role == 'buyer' ? 12 : 1,
        prefix: query.role == 'buyer'
            ? '买方订单'
            : query.status == null
                ? '作者订单'
                : '待付款订单',
      );
    });
    await _openOrders(tester, repository);
    final scroll = _orderScroll(tester);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();

    await tester.tap(find.text('作者订单'));
    await tester.pumpAndSettle();
    expect(find.text('作者订单 1'), findsOneWidget);
    await tester.tap(find.text('付款中'));
    await tester.pumpAndSettle();
    oldPage.complete(_page(2, total: 12));
    await tester.pumpAndSettle();

    expect(repository.requests, [
      _query(),
      _query(pageNum: 2),
      _query(role: 'seller'),
      _query(role: 'seller', status: OrderStatus.paying),
    ]);
    expect(find.text('待付款订单 1'), findsOneWidget);
    expect(find.text('作者订单 1'), findsNothing);
    expect(find.text('买方订单 11'), findsNothing);
  });
}

typedef _Query = ({String role, String? status, int pageNum, int pageSize});

_Query _query({String role = 'buyer', String? status, int pageNum = 1}) =>
    (role: role, status: status, pageNum: pageNum, pageSize: 10);

PagedData<Order> _page(int pageNum,
    {required int total, String prefix = '买方订单'}) {
  final start = (pageNum - 1) * 10 + 1;
  return PagedData(
    total: total,
    list: [
      for (var id = start; id < start + 10 && id <= total; id++)
        Order(
          orderId: id,
          workTitle: '$prefix $id',
          status: OrderStatus.confirmed,
        ),
    ],
  );
}

Future<void> _openOrders(
    WidgetTester tester, _OrderRepository repository) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 560);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [tradeRepositoryProvider.overrideWithValue(repository)],
      child: const MaterialApp(home: OrderListPage()),
    ),
  );
  await tester.pumpAndSettle();
}

ScrollController _orderScroll(WidgetTester tester) {
  final list = find.descendant(
    of: find.byType(RefreshIndicator),
    matching: find.byType(ListView),
  );
  return tester.widget<ListView>(list).controller!;
}

Future<void> _scrollToEnd(WidgetTester tester) async {
  final scroll = _orderScroll(tester);
  scroll.jumpTo(scroll.position.maxScrollExtent);
  await tester.pumpAndSettle();
}

class _OrderRepository extends Fake implements TradeRepository {
  _OrderRepository(this._loadPage);

  final Future<PagedData<Order>> Function(_Query) _loadPage;
  final requests = <_Query>[];

  @override
  Future<PagedData<Order>> appPageOrders({
    required String role,
    String? status,
    required int pageNum,
    required int pageSize,
  }) {
    final query =
        (role: role, status: status, pageNum: pageNum, pageSize: pageSize);
    requests.add(query);
    return _loadPage(query);
  }
}
