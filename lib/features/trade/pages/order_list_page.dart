import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/app_time.dart';
import '../data/trade_models.dart';
import '../data/trade_providers.dart';

/// 订单列表页（双Tab：买方订单 / 作者订单，状态筛选）。
class OrderListPage extends ConsumerStatefulWidget {
  const OrderListPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<OrderListPage> createState() => _OrderListPageState();
}

class _OrderListPageState extends ConsumerState<OrderListPage>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  static const _pageSize = 10;

  @override
  bool get wantKeepAlive => true;

  late final TabController _tabController;
  final _scrollController = ScrollController(keepScrollOffset: false);
  final _orders = <Order>[];
  final _seenOrderIds = <int>{};
  int _activeTab = 0;
  int _nextPage = 1;
  int _generation = 0;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  Object? _loadError;

  /// 每个 Tab 当前选中的状态筛选（null = 全部）
  String? _buyerStatus;
  String? _sellerStatus;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    _scrollController.addListener(_onScroll);
    _loadOrders();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String get _currentRole => _activeTab == 0 ? 'buyer' : 'seller';

  String? get _currentStatus => _activeTab == 0 ? _buyerStatus : _sellerStatus;

  void _onTabChanged() {
    if (_activeTab == _tabController.index) return;
    _activeTab = _tabController.index;
    _loadOrders();
  }

  void _onScroll() {
    if (_loadError == null && _scrollController.position.extentAfter <= 160) {
      _loadOrders(more: true);
    }
  }

  void _setStatus(String? status) {
    if (_currentStatus == status) return;
    if (_activeTab == 0) {
      _buyerStatus = status;
    } else {
      _sellerStatus = status;
    }
    _loadOrders();
  }

  Future<void> _loadOrders({bool more = false}) async {
    if (more && (_loading || _loadingMore || !_hasMore)) return;
    final page = more ? _nextPage : 1;
    final generation = more ? _generation : ++_generation;
    setState(() {
      _loading = !more;
      _loadingMore = more;
      _loadError = null;
      if (!more) {
        _orders.clear();
        _seenOrderIds.clear();
        _nextPage = 1;
        _hasMore = false;
      }
    });
    if (!more && _scrollController.hasClients) _scrollController.jumpTo(0);

    try {
      final result = await ref.read(tradeRepositoryProvider).appPageOrders(
            role: _currentRole,
            status: _currentStatus,
            pageNum: page,
            pageSize: _pageSize,
          );
      // 切换筛选或刷新后，旧请求的结果不再写入当前列表。
      if (!mounted || generation != _generation) return;
      setState(() {
        for (final order in result.list) {
          final id = order.orderId;
          if (id == null || _seenOrderIds.add(id)) _orders.add(order);
        }
        _nextPage = page + 1;
        _hasMore = result.list.isNotEmpty && page * _pageSize < result.total;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _loadError = error);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(
        title: widget.embedded ? null : const Text('我的订单'),
        automaticallyImplyLeading: !widget.embedded,
        primary: !widget.embedded,
        toolbarHeight: widget.embedded ? 0 : kToolbarHeight,
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.primary,
          labelColor: AppColors.text1,
          unselectedLabelColor: Colors.grey,
          tabs: const [
            Tab(text: '买方订单'),
            Tab(text: '作者订单'),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildStatusFilter(),
          Expanded(child: _buildList()),
        ],
      ),
    );
  }

  /// 状态筛选横向滚动
  Widget _buildStatusFilter() {
    const statuses = [
      (null, '全部'),
      (OrderStatus.confirmed, '待签署'),
      (OrderStatus.paying, '付款中'),
      (OrderStatus.delivering, '交割中'),
      (OrderStatus.completed, '已完成'),
    ];

    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemCount: statuses.length,
        itemBuilder: (_, i) {
          final (value, label) = statuses[i];
          final selected = _currentStatus == value;
          return GestureDetector(
            onTap: () => _setStatus(value),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: selected ? AppColors.primary : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: selected ? Colors.white : Colors.grey.shade700,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildList() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_orders.isEmpty && _loadError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 40, color: AppColors.text3),
            const SizedBox(height: 12),
            Text('加载失败: $_loadError',
                style: const TextStyle(color: AppColors.text3)),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _loadOrders,
              child: const Text('点击重试'),
            ),
          ],
        ),
      );
    }
    if (_orders.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.receipt_long_outlined,
                size: 48, color: Colors.grey.shade300),
            const SizedBox(height: 12),
            const Text('暂无订单',
                style: TextStyle(fontSize: 14, color: AppColors.text3)),
            const SizedBox(height: 6),
            const Text('去聊天中接受报价即可生成订单',
                style: TextStyle(fontSize: 12, color: AppColors.text3)),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadOrders,
      child: ListView.separated(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        itemCount: _orders.length + (_hasMore ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, index) {
          if (index < _orders.length) return _buildOrderItem(_orders[index]);
          return _buildLoadMore();
        },
      ),
    );
  }

  Widget _buildLoadMore() {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return Center(
      child: TextButton(
        onPressed: () => _loadOrders(more: true),
        child: Text(_loadError == null ? '加载更多' : '加载更多失败，点击重试'),
      ),
    );
  }

  Widget _buildOrderItem(Order order) {
    // 根据角色显示对方名称
    final String counterparty = _currentRole == 'buyer'
        ? (order.sellerName ?? '用户${order.sellerId}')
        : (order.buyerName ?? '用户${order.buyerId}');
    final String counterpartyLabel = _currentRole == 'buyer' ? '卖方' : '买方';
    return GestureDetector(
      onTap: () => context.push(
        '${RoutePath.orderDetail}?id=${order.orderId}',
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 第一行：作品名 + 状态
            Row(
              children: [
                Expanded(
                  child: Text(
                    order.workTitle ?? '未知作品',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                _buildStatusTag(order.status),
              ],
            ),
            const SizedBox(height: 8),
            // 第二行：金额 + 订单号
            Row(
              children: [
                Text(
                  order.amountYuan,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.text1,
                  ),
                ),
                const Spacer(),
                Text(
                  order.orderNo ?? '',
                  style: const TextStyle(fontSize: 11, color: AppColors.text3),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // 第三行：授权类型 + 对方 + 时间
            Row(
              children: [
                Text(
                  LicenseType.label(order.licenseType),
                  style: const TextStyle(fontSize: 12, color: AppColors.text2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$counterpartyLabel：$counterparty',
                    style: const TextStyle(fontSize: 12, color: AppColors.text2),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  _formatDate(order.createdAt),
                  style: const TextStyle(fontSize: 11, color: AppColors.text3),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusTag(String? status) {
    final Color color;
    switch (status) {
      case OrderStatus.confirmed:
        color = AppColors.primary;
      case OrderStatus.paying:
        color = AppColors.warning;
      case OrderStatus.escrowPending:
        color = AppColors.warning;
      case OrderStatus.delivering:
        color = AppColors.warning;
      case OrderStatus.completed:
        color = AppColors.success;
      case OrderStatus.cancelled:
        color = AppColors.text3;
      default:
        color = AppColors.text2;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        OrderStatus.label(status),
        style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w500),
      ),
    );
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    final b = AppTime.beijing(dt);
    return '${b.month}/${b.day} ${AppTime.two(b.hour)}:${AppTime.two(b.minute)}';
  }
}
