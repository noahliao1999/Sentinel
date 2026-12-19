import '../../core/local_store.dart';
import 'limitup_models.dart';

class LimitUpStore {
  LimitUpStore(this._store);

  final LocalStore _store;
  static const key = 'app.limitup.v1';

  List<LimitUpItem> _items = [];
  List<LimitUpItem> get items => List.unmodifiable(_items);
  bool get hasDemo => _items.any((item) => item.isDemo);

  Future<void> load() async {
    final rows = _store.readList(key);
    _items = rows.isEmpty
        ? _demoItems()
        : rows
            .map((row) => LimitUpItem.fromJson(Map<String, dynamic>.from(row)))
            .toList();
    if (rows.isEmpty) await persist();
  }

  Future<void> persist() => _store.writeList(
      key, _items.map((item) => item.toJson()).toList());

  Future<void> add(LimitUpItem item) async {
    _items = [item, ..._items];
    await persist();
  }

  Future<void> update(String id, LimitUpItem item) async {
    final index = _items.indexWhere((e) => e.id == id);
    if (index < 0) return;
    _items[index] = item;
    await persist();
  }

  Future<void> setStatus(String id, String status) async {
    final index = _items.indexWhere((e) => e.id == id);
    if (index < 0) return;
    _items[index] = _items[index].copyWith(status: status);
    await persist();
  }

  Future<void> remove(String id) async {
    _items.removeWhere((e) => e.id == id);
    await persist();
  }

  Future<void> clearDemo() async {
    _items.removeWhere((e) => e.isDemo);
    await persist();
  }

  List<LimitUpItem> _demoItems() => [
        LimitUpItem(
          id: 'demo-1', code: '示例 101', name: '三连板示例', boards: 3,
          sealAmount: 8600, planPrice: 12.36, positionPct: 10,
          status: '观察中', note: '仅演示字段，非实时行情', source: 'demo',
          createdAt: '示例数据',
        ),
        LimitUpItem(
          id: 'demo-2', code: '示例 102', name: '首板示例', boards: 1,
          sealAmount: 3200, planPrice: 8.10, positionPct: 5,
          status: '已封板', note: '', source: 'demo', createdAt: '示例数据',
        ),
      ];
}
