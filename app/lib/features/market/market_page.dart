import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../stock/stock_detail_route.dart';
import 'market_models.dart';
import 'market_repository.dart';

/// 市场模块：全量 A 股列表，每次进入页面实时拉取，本地筛选行业与搜索代码/名称。
class MarketPage extends StatefulWidget {
  const MarketPage({super.key, required this.store, this.repository});

  final LocalStore store;

  /// 可选：测试或外部注入自定义数据源；为空时按 store 里的服务地址自建。
  final MarketRepository? repository;

  @override
  State<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends State<MarketPage> {
  late final MarketRepository _repo;
  final _search = TextEditingController();

  MarketListResult? _data;
  String _industry = '全部';
  String _error = '';
  bool _loading = false;
  String? _loadedAt;

  String get _baseUrl {
    final url = widget.store.readString('server.baseUrl') ?? '';
    return url.trim().isEmpty ? ApiClient.defaultBaseUrl : url.trim();
  }

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? MarketRepository(ApiClient(baseUrl: _baseUrl));
    _load(); // 每次进入市场页都重新拉取
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final data = await _repo.stocks();
      if (!mounted) return;
      setState(() {
        _data = data;
        _loadedAt = DateTime.now().toString().substring(11, 19);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  List<MarketStock> get _filtered {
    final data = _data;
    if (data == null) return const <MarketStock>[];
    final kw = _search.text.trim().toLowerCase();
    return data.stocks.where((s) {
      final byIndustry = _industry == '全部' || s.industry == _industry;
      final byKeyword = kw.isEmpty ||
          s.tsCode.toLowerCase().contains(kw) ||
          s.code.contains(kw) ||
          s.name.toLowerCase().contains(kw);
      return byIndustry && byKeyword;
    }).toList();
  }

  void _openDetail(MarketStock s) {
    openStockDetail(context,
        code: s.tsCode,
        name: s.name,
        baseUrl: _baseUrl);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          PageHeader(
            title: '市场',
            description: '全市场 A 股列表，每次进入本页实时从 Tushare 拉取；按行业筛选，用代码或名称搜索，点击行查看详情。',
            trailing: FilledButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(_loading ? '拉取中…' : '重新拉取'),
            ),
          ),
          if (_error.isNotEmpty) ...[
            NoticeBanner(text: _error, color: AppColors.up),
            const SizedBox(height: 12),
          ],
          SectionCard(
            title: '股票列表',
            subtitle: _data == null
                ? (_loading ? '正在拉取全市场股票…' : '尚未加载')
                : '全量 ${_data!.total} 只 · 当前显示 ${rows.length} 只'
                    '${_loadedAt == null ? '' : ' · 拉取于 $_loadedAt'}',
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 190,
                    child: DropdownButtonFormField<String>(
                      value: _industry,
                      decoration: const InputDecoration(
                        labelText: '行业',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(value: '全部', child: Text('全部行业')),
                        ...(_data?.industries ?? <String>[])
                            .map((i) => DropdownMenuItem(value: i, child: Text(i))),
                      ],
                      onChanged: _data == null
                          ? null
                          : (v) => setState(() => _industry = v ?? '全部'),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: TextField(
                      controller: _search,
                      decoration: const InputDecoration(
                        labelText: '搜索代码或名称',
                        hintText: '如 000001 / 600519 / 平安银行 / 茅台',
                        prefixIcon: Icon(Icons.search, size: 18),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 10),
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _search.clear();
                      _industry = '全部';
                    }),
                    icon: const Icon(Icons.clear_all, size: 16),
                    label: const Text('清除筛选'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_loading && _data == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  ),
                )
              else if (rows.isEmpty)
                EmptyHint(text: _data == null ? '暂无数据' : '没有匹配的股票，试试其他代码或名称')
              else
                FitDataTable(
                  minTableWidth: 640,
                  horizontalPadding: 4,
                  child: DataTable(
                    headingRowHeight: 40,
                    dataRowMinHeight: 46,
                    dataRowMaxHeight: 52,
                    horizontalMargin: 10,
                    columnSpacing: 14,
                    // 整行点击：水波纹覆盖整行
                    showCheckboxColumn: false,
                    columns: const [
                      DataColumn(label: Text('名称 / 代码', style: _headingStyle)),
                      DataColumn(label: Text('行业', style: _headingStyle)),
                      DataColumn(label: Text('地区', style: _headingStyle)),
                      DataColumn(label: Text('上市日期', style: _headingStyle)),
                    ],
                    rows: rows.map((s) {
                      return DataRow(
                        onSelectChanged: (_) => _openDetail(s),
                        cells: [
                          DataCell(Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.name,
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink)),
                              Text(s.tsCode,
                                  style: const TextStyle(
                                      fontSize: 10, color: AppColors.muted)),
                            ],
                          )),
                          DataCell(Text(s.industry,
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.inkSoft))),
                          DataCell(Text(s.area,
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.inkSoft))),
                          DataCell(Text(s.listDate,
                              style: AppTheme.number.copyWith(fontSize: 11))),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              const SizedBox(height: 10),
              const Text(
                '数据每次进入本页或点「重新拉取」都会实时从 Tushare stock_basic 获取，不使用本地缓存；'
                '行业筛选与代码/名称搜索在已拉取的数据里即时过滤。点击任意股票行打开个股详情。',
                style: TextStyle(fontSize: 10, color: AppColors.muted, height: 1.5),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static const _headingStyle = TextStyle(
      fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted);
}
