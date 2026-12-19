import '../../core/local_store.dart';
import 'leaders_models.dart';

class LeadersStore {
  LeadersStore(this._store);

  final LocalStore _store;
  static const key = 'app.leaders.v1';

  List<LeaderItem> _items = [];
  List<LeaderItem> get items => List.unmodifiable(_items);
  bool get hasDemo => _items.any((item) => item.isDemo);

  Future<void> load() async {
    final rows = _store.readList(key);
    _items = rows.isEmpty
        ? _demoItems()
        : rows
            .map((row) => LeaderItem.fromJson(Map<String, dynamic>.from(row)))
            .toList();
    if (rows.isEmpty) await persist();
  }

  Future<void> persist() => _store.writeList(
      key, _items.map((item) => item.toJson()).toList());

  Future<void> add(LeaderItem item) async {
    _items = [item, ..._items];
    await persist();
  }

  Future<void> update(String id, LeaderItem item) async {
    final index = _items.indexWhere((e) => e.id == id);
    if (index < 0) return;
    _items[index] = item;
    await persist();
  }

  Future<void> remove(String id) async {
    _items.removeWhere((e) => e.id == id);
    await persist();
  }

  Future<void> toggleWatch(String id) async {
    final index = _items.indexWhere((e) => e.id == id);
    if (index < 0) return;
    final item = _items[index];
    item.watched = !item.watched;
    await persist();
  }

  Future<void> clearDemo() async {
    _items.removeWhere((e) => e.isDemo);
    await persist();
  }

  List<LeaderItem> _demoItems() {
    const now = '示例数据';
    return [
      LeaderItem(
        id: 'demo-1', code: '示例 001', name: '半导体龙一', sector: '半导体',
        changePct: 9.98, reason: '板块涨幅居前，成交量放大（示例）',
        note: '仅演示字段，需接入实时数据后替换', watched: false,
        source: 'demo', updatedAt: now,
      ),
      LeaderItem(
        id: 'demo-2', code: '示例 002', name: '算力龙一', sector: '人工智能',
        changePct: 6.42, reason: '消息催化，龙头地位明确（示例）',
        note: '', watched: true, source: 'demo', updatedAt: now,
      ),
      LeaderItem(
        id: 'demo-3', code: '示例 003', name: '储能龙一', sector: '新能源',
        changePct: -1.35, reason: '板块分歧，注意回撤（示例）',
        note: '', watched: false, source: 'demo', updatedAt: now,
      ),
    ];
  }
}
